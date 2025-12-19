//
//  PCMRingBuffer.swift
//  MiniMP3
//
//  Created by Jake Bromberg on 12/19/25.
//

import Atomics

/// A lock-free single-producer, single-consumer ring buffer for PCM samples.
/// Producer: decode thread. Consumer: audio render callback (real-time thread).
/// MUST be lock-free — no blocking, no allocations in read path.
public final class PCMRingBuffer: @unchecked Sendable {
    private let buffer: UnsafeMutableBufferPointer<Float>
    private let capacity: Int
    
    private let readIndex = ManagedAtomic<Int>(0)
    private let writeIndex = ManagedAtomic<Int>(0)
    
    /// Create a PCM ring buffer.
    /// - Parameter capacity: Number of Float samples (not frames). Default ~1 second at 44.1kHz stereo.
    public init(capacity: Int = 88200) {
        self.capacity = capacity
        self.buffer = .allocate(capacity: capacity)
        buffer.initialize(repeating: 0)
    }
    
    deinit {
        buffer.baseAddress?.deinitialize(count: capacity)
        buffer.deallocate()
    }
    
    /// Number of samples available to read. Called from audio thread.
    public var availableToRead: Int {
        let write = writeIndex.load(ordering: .acquiring)
        let read = readIndex.load(ordering: .relaxed)
        if write >= read {
            return write - read
        } else {
            return capacity - read + write
        }
    }
    
    /// Space available to write. Called from decode thread.
    public var availableToWrite: Int {
        // Reserve one slot to distinguish full from empty
        return capacity - 1 - availableToRead
    }
    
    /// Write samples from decode thread.
    /// - Returns: Number of samples actually written.
    @discardableResult
    public func write(_ samples: UnsafeBufferPointer<Float>) -> Int {
        let available = availableToWrite
        let toWrite = min(available, samples.count)
        guard toWrite > 0 else { return 0 }
        
        var write = writeIndex.load(ordering: .relaxed)
        for i in 0..<toWrite {
            buffer[write] = samples[i]
            write = (write + 1) % capacity
        }
        writeIndex.store(write, ordering: .releasing)
        return toWrite
    }
    
    /// Write samples from an array.
    @discardableResult
    public func write(_ samples: [Float]) -> Int {
        samples.withUnsafeBufferPointer { write($0) }
    }
    
    /// Read samples into output buffer. Called from audio render callback.
    /// Fills with silence if underrun. MUST be non-blocking.
    /// - Returns: Number of actual samples read (rest is silence).
    @discardableResult
    public func read(into output: UnsafeMutableBufferPointer<Float>) -> Int {
        let available = availableToRead
        let toRead = min(available, output.count)
        
        // Fill remainder with silence if underrun
        if toRead < output.count {
            for i in toRead..<output.count {
                output[i] = 0.0
            }
        }
        
        guard toRead > 0 else { return 0 }
        
        var read = readIndex.load(ordering: .relaxed)
        for i in 0..<toRead {
            output[i] = buffer[read]
            read = (read + 1) % capacity
        }
        readIndex.store(read, ordering: .releasing)
        return toRead
    }
    
    /// Reset the buffer (call only when not in use).
    public func reset() {
        readIndex.store(0, ordering: .relaxed)
        writeIndex.store(0, ordering: .relaxed)
    }
}
