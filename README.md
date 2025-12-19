# MiniMP3

A Swift wrapper for the [minimp3](https://github.com/lieff/minimp3) library with HTTP streaming and real-time audio playback.

## Features

- 🎵 **HTTP MP3 Streaming** — Play live radio streams and MP3 URLs
- 🔊 **Real-time Audio Playback** — AVAudioEngine with lock-free render callback
- 📊 **Audio Analysis Callback** — Receive decoded PCM data for FFT, level metering, visualization
- 🧵 **Thread-safe Architecture** — Dual-buffer design for real-time audio safety
- ⚡ **Swift 6 Concurrency** — Strict concurrency mode with `@Observable` state

## Requirements

- iOS 18+ / macOS 15+ / tvOS 18+ / watchOS 11+ / visionOS 2+
- Swift 6.0+

## Installation

Add to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/jakebromberg/MiniMP3Player.git", from: "1.0.0")
]
```

Then add `MiniMP3` to your target dependencies.

## Usage

### Basic Playback

```swift
import MiniMP3

let player = StreamPlayer()

// Start playing
player.play(url: URL(string: "https://audio-mp3.ibiblio.org/wxyc.mp3")!)

// Observe state changes
print(player.state)      // .idle, .connecting, .buffering, .playing, .error, .stopped
print(player.sampleRate) // 44100
print(player.channels)   // 2

// Stop
player.stop()
```

### Audio Analysis

```swift
player.onPCMData = { samples, sampleRate, channels in
    // Called from decode thread with interleaved Float samples
    // Use for FFT, level metering, visualization, etc.
    let rms = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
    let dB = 10 * log10(rms)
    print("Level: \(dB) dB")
}
```

## Architecture

```
URLSession ──► MP3ByteBuffer ──► DecodeQueue ──► PCMRingBuffer ──► AVAudioSourceNode
              (blocking)                         (lock-free)
```

| Component | Purpose |
|-----------|---------|
| `MP3ByteBuffer` | Blocking SPSC buffer for network → decoder |
| `PCMRingBuffer` | Lock-free SPSC buffer using swift-atomics |
| `MP3StreamDecoder` | Decode loop on dedicated DispatchQueue |
| `AudioEnginePlayer` | AVAudioEngine with lock-free render callback |
| `StreamPlayer` | Public API with `@Observable` state |

## CLI Test App

```bash
swift run RadioCLI
```

```
🎵 MiniMP3 Stream Player
========================
URL: https://audio-mp3.ibiblio.org/wxyc.mp3

State: Connecting...
State: Buffering... 21%
State: Playing! 🎶
  Sample Rate: 44100 Hz
  Channels: 2
```

## License

This project wraps [minimp3](https://github.com/lieff/minimp3), which is public domain (CC0).
