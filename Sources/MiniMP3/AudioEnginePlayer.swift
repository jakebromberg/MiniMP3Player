//
//  AudioEnginePlayer.swift
//  MiniMP3
//
//  Created by Jake Bromberg on 12/19/25.
//

import AVFoundation
import Atomics

/// Plays PCM audio from a PCMRingBuffer using AVAudioEngine.
/// The render callback is lock-free for real-time audio.
public final class AudioEnginePlayer: @unchecked Sendable {
    
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let pcmBuffer: PCMRingBuffer
    
    /// Pre-allocated scratch buffer for de-interleaving (avoids RT allocation)
    private var scratchBuffer: UnsafeMutablePointer<Float>?
    private var scratchCapacity: Int = 0
    
    /// Atomic flag for underrun detection (checked from non-RT thread)
    private let underrunFlag = ManagedAtomic<Bool>(false)
    
    public private(set) var isPlaying = false
    
    /// Check if an underrun occurred since last check. Resets the flag.
    public var didUnderrun: Bool {
        underrunFlag.exchange(false, ordering: .relaxed)
    }
    
    /// Optional callback to receive PCM data for audio analysis.
    /// Called from the decode thread (not RT), receives interleaved samples.
    public var onPCMData: ((_ samples: UnsafeBufferPointer<Float>, _ sampleRate: Int, _ channels: Int) -> Void)?
    
    public init(pcmBuffer: PCMRingBuffer) {
        self.pcmBuffer = pcmBuffer
    }
    
    deinit {
        scratchBuffer?.deallocate()
    }
    
    /// Configure and prepare the audio engine.
    /// - Parameters:
    ///   - sampleRate: Sample rate in Hz.
    ///   - channels: Number of channels.
    public func configure(sampleRate: Double, channels: Int) throws {
        // Stop if already running
        if engine.isRunning {
            engine.stop()
        }
        
        // Remove old source node
        if let oldNode = sourceNode {
            engine.detach(oldNode)
        }
        
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: AVAudioChannelCount(channels),
            interleaved: false
        ) else {
            throw AudioEngineError.invalidFormat
        }
        
        // Pre-allocate scratch buffer for de-interleaving
        // Typical max buffer size is 4096 frames
        let maxFrames = 4096
        let requiredCapacity = maxFrames * channels
        
        if scratchCapacity < requiredCapacity {
            scratchBuffer?.deallocate()
            scratchBuffer = .allocate(capacity: requiredCapacity)
            scratchCapacity = requiredCapacity
        }
        
        // Capture for render callback (avoid capturing self)
        let buffer = pcmBuffer
        let scratch = scratchBuffer!
        let channelCount = channels
        let underrunAtomic = underrunFlag
        
        sourceNode = AVAudioSourceNode(format: format) { 
            isSilence, _, frameCount, audioBufferList -> OSStatus in
            
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            let totalSamples = frames * channelCount
            
            // Read interleaved samples into pre-allocated scratch buffer
            let outputPtr = UnsafeMutableBufferPointer(start: scratch, count: totalSamples)
            let samplesRead = buffer.read(into: outputPtr)
            
            if samplesRead == 0 {
                isSilence.pointee = true
                // Fill all channels with silence
                for bufferIndex in 0..<ablPointer.count {
                    guard let data = ablPointer[bufferIndex].mData else { continue }
                    let channelPtr = data.assumingMemoryBound(to: Float.self)
                    for i in 0..<frames {
                        channelPtr[i] = 0.0
                    }
                }
                // Set atomic flag instead of calling callback on RT thread
                underrunAtomic.store(true, ordering: .relaxed)
                return noErr
            }
            
            // De-interleave: [L0, R0, L1, R1, ...] -> separate [L0, L1, ...] [R0, R1, ...]
            for bufferIndex in 0..<ablPointer.count {
                guard let data = ablPointer[bufferIndex].mData else { continue }
                let channelPtr = data.assumingMemoryBound(to: Float.self)
                
                for frame in 0..<frames {
                    let interleavedIndex = frame * channelCount + bufferIndex
                    if interleavedIndex < samplesRead {
                        channelPtr[frame] = scratch[interleavedIndex]
                    } else {
                        channelPtr[frame] = 0.0
                    }
                }
            }
            
            return noErr
        }
        
        engine.attach(sourceNode!)
        engine.connect(sourceNode!, to: engine.mainMixerNode, format: format)
        
        engine.prepare()
    }
    
    /// Start audio playback.
    public func start() throws {
        guard !engine.isRunning else { return }
        try engine.start()
        isPlaying = true
    }
    
    /// Stop audio playback.
    public func stop() {
        engine.stop()
        isPlaying = false
    }
    
    /// Pause audio playback.
    public func pause() {
        engine.pause()
        isPlaying = false
    }
}

public enum AudioEngineError: Error, Sendable {
    case invalidFormat
}
