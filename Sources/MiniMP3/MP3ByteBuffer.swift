//
//  MP3ByteBuffer.swift
//  MiniMP3
//
//  Created by Jake Bromberg on 12/19/25.
//

import Foundation
import Dispatch

/// A blocking single-producer, single-consumer buffer for MP3 byte data.
/// Producer: URLSession data delegate. Consumer: decode thread.
/// Blocking is acceptable here as both threads are non-real-time.
public final class MP3ByteBuffer: @unchecked Sendable {
    private var buffer: [UInt8]
    private let capacity: Int
    private var readIndex = 0
    private var writeIndex = 0
    private var count = 0
    
    private let lock = NSLock()
    private let dataAvailable = DispatchSemaphore(value: 0)
    
    private var isEOF = false
    private var isCancelled = false
    
    public init(capacity: Int = 512 * 1024) { // 512KB default
        self.capacity = capacity
        self.buffer = [UInt8](repeating: 0, count: capacity)
    }
    
    /// Write data into the buffer. Called by URLSession data delegate.
    /// Blocks if buffer is full.
    public func write(_ data: Data) {
        var offset = 0
        
        while offset < data.count {
            lock.lock()
            if isCancelled {
                lock.unlock()
                return
            }
            
            // Write as many bytes as we can fit
            let spaceAvailable = capacity - count
            let toWrite = min(spaceAvailable, data.count - offset)
            
            if toWrite > 0 {
                // Batch write
                for i in 0..<toWrite {
                    buffer[writeIndex] = data[data.startIndex + offset + i]
                    writeIndex = (writeIndex + 1) % capacity
                }
                count += toWrite
                offset += toWrite
                lock.unlock()
                
                // Signal data available (batch signal)
                for _ in 0..<toWrite {
                    dataAvailable.signal()
                }
            } else {
                lock.unlock()
                // Buffer full, yield and retry
                Thread.sleep(forTimeInterval: 0.001)
            }
        }
    }
    
    /// Read data from the buffer. Called by minimp3 read callback.
    /// Blocks until requested amount is available or EOF/cancelled.
    public func read(into dest: UnsafeMutableRawPointer, count requestedCount: Int) -> Int {
        let destPtr = dest.assumingMemoryBound(to: UInt8.self)
        var bytesRead = 0
        
        while bytesRead < requestedCount {
            lock.lock()
            if isCancelled {
                lock.unlock()
                return bytesRead
            }
            if isEOF && count == 0 {
                lock.unlock()
                return bytesRead
            }
            
            // Read available bytes (batch read)
            let toRead = min(count, requestedCount - bytesRead)
            for _ in 0..<toRead {
                destPtr[bytesRead] = buffer[readIndex]
                readIndex = (readIndex + 1) % capacity
                count -= 1
                bytesRead += 1
            }
            lock.unlock()
            
            if bytesRead < requestedCount {
                // Wait for more data
                let result = dataAvailable.wait(timeout: .now() + .milliseconds(100))
                if result == .timedOut {
                    lock.lock()
                    if (isEOF && count == 0) || isCancelled {
                        lock.unlock()
                        return bytesRead
                    }
                    lock.unlock()
                }
            }
        }
        
        return bytesRead
    }
    
    /// Signal end of stream.
    public func signalEOF() {
        lock.lock()
        isEOF = true
        lock.unlock()
        dataAvailable.signal()
    }
    
    /// Cancel and wake up any waiting threads.
    public func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
        dataAvailable.signal()
    }
    
    /// Reset buffer state for reuse.
    public func reset() {
        lock.lock()
        readIndex = 0
        writeIndex = 0
        count = 0
        isEOF = false
        isCancelled = false
        lock.unlock()
    }
    
    /// Current amount of data available to read.
    public var availableBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
