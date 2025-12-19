//
//  StreamPlayer.swift
//  MiniMP3
//
//  Created by Jake Bromberg on 12/19/25.
//

import Foundation
import Observation

/// Player state.
public enum PlayerState: Sendable, Equatable {
    case idle
    case connecting
    case buffering(progress: Double)
    case playing
    case error(PlayerError)
    case stopped
}

/// Player errors.
public enum PlayerError: Error, Sendable, Equatable {
    case networkError(String)
    case decodingError(String)
    case audioError(String)
}

/// HTTP MP3 stream player with Observable state.
@Observable
public final class StreamPlayer: NSObject, @unchecked Sendable {
    
    // MARK: - Observable State
    
    public private(set) var state: PlayerState = .idle
    public private(set) var sampleRate: Int = 0
    public private(set) var channels: Int = 0
    
    // MARK: - Callbacks
    
    /// Callback to receive decoded PCM data for audio analysis.
    /// Called from the decode thread with interleaved samples.
    /// Parameters: samples buffer, sample rate, channel count
    public var onPCMData: ((_ samples: UnsafeBufferPointer<Float>, _ sampleRate: Int, _ channels: Int) -> Void)?
    
    // MARK: - Private
    
    private let byteBuffer = MP3ByteBuffer(capacity: 512 * 1024) // 512KB
    private let pcmBuffer = PCMRingBuffer(capacity: 176400) // ~2s at 44.1kHz stereo
    
    private var decoder: MP3StreamDecoder?
    private var audioPlayer: AudioEnginePlayer?
    
    private var urlSession: URLSession?
    private var dataTask: URLSessionDataTask?
    
    private var totalBytesReceived: Int = 0
    private let bufferThreshold = 64 * 1024 // 64KB before starting playback
    
    // MARK: - Lifecycle
    
    public override init() {
        super.init()
    }
    
    deinit {
        stop()
    }
    
    // MARK: - Public API
    
    /// Start playing from the given URL.
    public func play(url: URL) {
        stop()
        
        state = .connecting
        totalBytesReceived = 0
        
        // Reset buffers
        byteBuffer.reset()
        pcmBuffer.reset()
        
        // Setup decoder
        decoder = MP3StreamDecoder(byteBuffer: byteBuffer, pcmBuffer: pcmBuffer)
        decoder?.onFormatDetected = { [weak self] sampleRate, channels in
            self?.handleFormatDetected(sampleRate: sampleRate, channels: channels)
        }
        decoder?.onComplete = { [weak self] error in
            self?.handleDecodeComplete(error: error)
        }
        // Forward PCM data callback
        decoder?.onPCMData = { [weak self] samples, sampleRate, channels in
            self?.onPCMData?(samples, sampleRate, channels)
        }
        
        // Setup audio player
        audioPlayer = AudioEnginePlayer(pcmBuffer: pcmBuffer)
        
        // Setup URL session
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 0 // No timeout for streaming
        urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        
        // Start data task
        dataTask = urlSession?.dataTask(with: url)
        dataTask?.resume()
        
        // Start decoder
        decoder?.start()
    }
    
    /// Stop playback.
    public func stop() {
        dataTask?.cancel()
        dataTask = nil
        
        urlSession?.invalidateAndCancel()
        urlSession = nil
        
        decoder?.stop()
        decoder = nil
        
        audioPlayer?.stop()
        audioPlayer = nil
        
        byteBuffer.cancel()
        
        if state != .idle {
            state = .stopped
        }
    }
    
    // MARK: - Private
    
    private func handleFormatDetected(sampleRate: Int, channels: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sampleRate = sampleRate
            self.channels = channels
            
            do {
                try self.audioPlayer?.configure(sampleRate: Double(sampleRate), channels: channels)
            } catch {
                self.state = .error(.audioError(error.localizedDescription))
            }
        }
    }
    
    private func handleDecodeComplete(error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let error {
                self.state = .error(.decodingError(error.localizedDescription))
            } else {
                self.state = .stopped
            }
        }
    }
    
    private func startPlaybackIfReady() {
        guard totalBytesReceived >= bufferThreshold else { return }
        guard case .buffering = state else { return }
        
        do {
            try audioPlayer?.start()
            state = .playing
        } catch {
            state = .error(.audioError(error.localizedDescription))
        }
    }
}

// MARK: - URLSessionDataDelegate

extension StreamPlayer: URLSessionDataDelegate {
    
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        DispatchQueue.main.async { [weak self] in
            self?.state = .buffering(progress: 0)
        }
        completionHandler(.allow)
    }
    
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        totalBytesReceived += data.count
        byteBuffer.write(data)
        
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            
            if case .buffering = self.state {
                let progress = min(1.0, Double(self.totalBytesReceived) / Double(self.bufferThreshold))
                self.state = .buffering(progress: progress)
                self.startPlaybackIfReady()
            }
        }
    }
    
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        byteBuffer.signalEOF()
        
        if let error, (error as NSError).code != NSURLErrorCancelled {
            DispatchQueue.main.async { [weak self] in
                self?.state = .error(.networkError(error.localizedDescription))
            }
        }
    }
}
