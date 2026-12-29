import Foundation
import SwiftUI
import UIKit

// MARK: - Orbit Palette

enum OrbitPalette {
    static let void = Color(red: 0.010, green: 0.015, blue: 0.040)
    static let deepSpace = Color(red: 0.025, green: 0.040, blue: 0.095)
    static let surface = Color(red: 0.055, green: 0.075, blue: 0.135).opacity(0.78)
    static let cyan = Color(red: 0.24, green: 0.82, blue: 1.00)
    static let blue = Color(red: 0.25, green: 0.43, blue: 1.00)
    static let violet = Color(red: 0.66, green: 0.34, blue: 1.00)
    static let edge = LinearGradient(
        colors: [cyan.opacity(0.42), blue.opacity(0.20), violet.opacity(0.34)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Orbit Animation Policy

enum OrbitAnimationPolicy {
    static func shouldAnimate(reduceMotion: Bool, sceneActive: Bool,
                              tabActive: Bool, isVisible: Bool) -> Bool {
        !reduceMotion && sceneActive && tabActive && isVisible
    }
}

// MARK: - Orbit Background

/// A console-inspired backdrop. Its deterministic particles avoid random layout
/// churn, and Reduce Motion freezes the timeline at a calm representative frame.
struct OrbitBackground: View {

    // MARK: - Dependencies and State

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTabIsActive) private var appTabIsActive
    @State private var isVisible = false
    @State private var frozenPhase = Date.now.timeIntervalSinceReferenceDate

    private var shouldAnimate: Bool {
        OrbitAnimationPolicy.shouldAnimate(reduceMotion: reduceMotion,
                                           sceneActive: scenePhase == .active,
                                           tabActive: appTabIsActive,
                                           isVisible: isVisible)
    }

    // MARK: - View

    var body: some View {
        Group {
            if shouldAnimate {
                // Construct an active schedule rather than resuming one that
                // was initially paused. Hidden tabs do not own a live clock.
                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { timeline in
                    canvas(phase: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                canvas(phase: reduceMotion ? 0 : frozenPhase)
            }
        }
        .background(OrbitPalette.void)
        .onAppear { isVisible = true }
        .onDisappear {
            frozenPhase = Date.now.timeIntervalSinceReferenceDate
            isVisible = false
        }
        .onChange(of: shouldAnimate, initial: true) { _, active in
            if !active { frozenPhase = Date.now.timeIntervalSinceReferenceDate }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // MARK: - Supporting Views and Actions

    private func canvas(phase: Double) -> some View {
        Canvas { context, size in Self.draw(in: context, size: size, phase: phase) }
    }

    static func draw(in context: GraphicsContext, size: CGSize, phase: Double) {
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [OrbitPalette.void, OrbitPalette.deepSpace, OrbitPalette.void]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: size.height)
            )
        )

        drawParticles(in: context, size: size, phase: phase)
        drawWave(in: context, size: size, phase: phase, baseline: 0.54,
                 amplitude: 0.060, color: OrbitPalette.cyan, width: 1.2)
        drawWave(in: context, size: size, phase: phase * 0.72 + 1.8, baseline: 0.61,
                 amplitude: 0.085, color: OrbitPalette.violet, width: 1.0)
    }

    private static func drawWave(in context: GraphicsContext, size: CGSize, phase: Double,
                          baseline: Double, amplitude: Double, color: Color, width: CGFloat) {
        var path = Path()
        let step = max(4.0, size.width / 90.0)
        var x = 0.0
        while x <= size.width + step {
            let progress = x / max(size.width, 1)
            let y = size.height * baseline
                + sin(progress * .pi * 2.2 + phase * 0.24) * size.height * amplitude
                + sin(progress * .pi * 5.0 - phase * 0.15) * size.height * amplitude * 0.25
            if x == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
            x += step
        }
        context.stroke(path, with: .color(color.opacity(0.34)), lineWidth: width)
        context.stroke(path, with: .color(color.opacity(0.08)), lineWidth: width + 12)
    }

    private static func drawParticles(in context: GraphicsContext, size: CGSize, phase: Double) {
        for index in 0..<28 {
            let seed = Double((index * 73 + 19) % 101) / 101.0
            let second = Double((index * 47 + 11) % 97) / 97.0
            let drift = (phase * (2.0 + second * 3.0)).truncatingRemainder(dividingBy: max(size.height, 1))
            let x = seed * size.width
            let y = (second * size.height + drift).truncatingRemainder(dividingBy: max(size.height, 1))
            let diameter = 0.8 + seed * 1.8
            let rect = CGRect(x: x, y: y, width: diameter, height: diameter)
            context.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.10 + second * 0.22)))
        }
    }
}
