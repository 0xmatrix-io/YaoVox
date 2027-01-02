// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Timing hints for the 16 kHz remote stream, independent of ASR latency.
/// Silence can shorten a navigation debounce. It never ends a recording,
/// commits an incomplete target or authorizes a preference change.
struct SpeechPace {
    private var energy = 0.0
    private var count = 0
    private var floor = 55.0
    private var voiced = 0
    private var quiet = 0
    private var speech = false
    private(set) var breaks = 0
    var paused:Bool {speech && quiet >= 11}

    mutating func observe(_ samples:[Int16]) {
        for sample in samples {
            let value = Double(sample)
            energy += value*value
            count += 1
            guard count == 320 else {continue}
            let rms = (energy/320).squareRoot()
            count = 0
            energy = 0
            if rms > max(160,floor*3) {
                if paused { speech = false }
                voiced = min(4,voiced+1)
                quiet = 0
                if voiced == 4 {speech = true}
            } else {
                // Estimate background level only from frames below the gate.
                floor = max(20,min(600,floor + 0.06*(rms-floor)))
                voiced = max(0,voiced-1)
                quiet += 1
                if speech && quiet == 11 {breaks += 1}
            }
        }
    }
}
