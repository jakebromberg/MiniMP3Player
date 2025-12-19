//
//  main.swift
//  RadioCLI
//
//  Created by Jake Bromberg on 12/19/25.
//

import MiniMP3
import Foundation

@main
struct RadioCLI {
    static func main() async throws {
        let streamURL = URL(string: "https://audio-mp3.ibiblio.org/wxyc.mp3")!
        
        print("🎵 MiniMP3 Stream Player")
        print("========================")
        print("URL: \(streamURL)")
        print()
        
        let player = StreamPlayer()
        
        // Start playback
        player.play(url: streamURL)
        
        print("Press Ctrl+C to stop...")
        print()
        
        // Handle SIGINT
        signal(SIGINT) { _ in
            print("\n\nStopping...")
            exit(0)
        }
        
        // Poll state and print changes
        var lastState: PlayerState?
        var lastSampleRate = 0
        
        while true {
            let currentState = player.state
            
            if currentState != lastState {
                lastState = currentState
                switch currentState {
                case .idle:
                    print("State: Idle")
                case .connecting:
                    print("State: Connecting...")
                case .buffering(let progress):
                    let percent = Int(progress * 100)
                    print("State: Buffering... \(percent)%")
                case .playing:
                    print("State: Playing! 🎶")
                case .error(let error):
                    print("Error: \(error)")
                case .stopped:
                    print("State: Stopped")
                }
            }
            
            // Print format info once
            if player.sampleRate > 0 && lastSampleRate == 0 {
                lastSampleRate = player.sampleRate
                print("  Sample Rate: \(player.sampleRate) Hz")
                print("  Channels: \(player.channels)")
            }
            
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
