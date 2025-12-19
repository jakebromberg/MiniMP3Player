//
//  MP3StreamDecoder.swift
//  MiniMP3
//
//  Created by Jake Bromberg on 12/19/25.
//

import CMinimp3
import Foundation

/// Decodes MP3 data from an MP3ByteBuffer and writes PCM samples to a PCMRingBuffer.
/// Runs on a dedicated DispatchQueue (not a Swift Task) to avoid blocking the cooperative pool.
public final class MP3StreamDecoder: @unchecked Sendable {
    
    private let byteBuffer: MP3ByteBuffer
    private let pcmBuffer: PCMRingBuffer
    private let decodeQueue = DispatchQueue(label: "com.minimp3.decode", qos: .userInitiated)
    
    private var isRunning = false
    private var decoder = mp3dec_t()
    
    /// Audio format info, populated after first frame decoded.
    public private(set) var sampleRate: Int = 0
    public private(set) var channels: Int = 0
    
    /// Callback when format is detected.
    public var onFormatDetected: ((Int, Int) -> Void)?
    
    /// Callback when decoding encounters an error or EOF.
    public var onComplete: ((Error?) -> Void)?
    
    /// Callback to receive decoded PCM data for audio analysis.
    /// Called from the decode thread with interleaved samples.
    /// Parameters: samples buffer, sample rate, channel count
    public var onPCMData: ((_ samples: UnsafeBufferPointer<Float>, _ sampleRate: Int, _ channels: Int) -> Void)?
    
    public init(byteBuffer: MP3ByteBuffer, pcmBuffer: PCMRingBuffer) {
        self.byteBuffer = byteBuffer
        self.pcmBuffer = pcmBuffer
    }
    
    /// Start the decode loop on a dedicated thread.
    public func start() {
        guard !isRunning else { return }
        isRunning = true
        
        decodeQueue.async { [weak self] in
            self?.decodeLoop()
        }
    }
    
    /// Stop decoding.
    public func stop() {
        isRunning = false
        byteBuffer.cancel()
    }
    
    private func decodeLoop() {
        mp3dec_init(&decoder)
        
        // Buffer for input MP3 data - minimp3 needs at least MINIMP3_BUF_SIZE
        let inputBufferSize = 16 * 1024 // 16KB
        let inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: inputBufferSize)
        defer { inputBuffer.deallocate() }
        
        // Buffer for decoded PCM samples
        let maxSamples = Int(MINIMP3_MAX_SAMPLES_PER_FRAME)
        let pcmOutput = UnsafeMutablePointer<Float>.allocate(capacity: maxSamples)
        defer { pcmOutput.deallocate() }
        
        var inputFilled = 0
        var inputConsumed = 0
        var formatDetected = false
        
        while isRunning {
            // Refill input buffer if needed
            if inputFilled - inputConsumed < 4096 && isRunning {
                // Move remaining data to front
                if inputConsumed > 0 {
                    let remaining = inputFilled - inputConsumed
                    if remaining > 0 {
                        memmove(inputBuffer, inputBuffer.advanced(by: inputConsumed), remaining)
                    }
                    inputFilled = remaining
                    inputConsumed = 0
                }
                
                // Read more data (this blocks until data available or EOF)
                let toRead = inputBufferSize - inputFilled
                let bytesRead = byteBuffer.read(
                    into: inputBuffer.advanced(by: inputFilled),
                    count: toRead
                )
                
                if bytesRead == 0 && inputFilled == 0 {
                    // EOF with no data left
                    break
                }
                
                inputFilled += bytesRead
            }
            
            guard isRunning else { break }
            
            // Decode a frame
            var frameInfo = mp3dec_frame_info_t()
            let samples = mp3dec_decode_frame(
                &decoder,
                inputBuffer.advanced(by: inputConsumed),
                Int32(inputFilled - inputConsumed),
                pcmOutput,
                &frameInfo
            )
            
            if frameInfo.frame_bytes > 0 {
                inputConsumed += Int(frameInfo.frame_bytes)
            } else if inputFilled - inputConsumed > 0 {
                // No valid frame found, skip a byte
                inputConsumed += 1
            }
            
            if samples > 0 {
                let channelCount = Int(frameInfo.channels)
                let sampleCount = Int(samples) * channelCount
                let currentSampleRate = Int(frameInfo.hz)
                
                if !formatDetected {
                    self.sampleRate = currentSampleRate
                    self.channels = channelCount
                    formatDetected = true
                    onFormatDetected?(self.sampleRate, channelCount)
                }
                
                // Deliver PCM data to callback for audio analysis
                let pcmBufferPtr = UnsafeBufferPointer(start: pcmOutput, count: sampleCount)
                onPCMData?(pcmBufferPtr, currentSampleRate, channelCount)
                
                // Write to PCM buffer, waiting if full
                var written = 0
                
                while written < sampleCount && isRunning {
                    let remainingCount = sampleCount - written
                    let slice = UnsafeBufferPointer(start: pcmOutput.advanced(by: written), count: remainingCount)
                    let count = pcmBuffer.write(slice)
                    written += count
                    
                    if count == 0 {
                        // Buffer full, wait a bit
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                }
            }
        }
        
        onComplete?(nil)
    }
}
