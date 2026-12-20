#!/usr/bin/env swift
import AppKit
import Foundation
import ImageIO
import SwiftUI

// Renders Mindsurf's exact Listening / Thinking / Working status HUD on a plain white background
// at 3x Retina scale for README.md.
// Usage: swift scripts/render_readme_hud.swift [outputPngPath]

struct HUDStateSpec: Identifiable {
    let id: String
    let label: String
    let isListening: Bool
    let orbitAngle: Double
    let outer: Color
    let core: Color
    let rim: Color
}

struct HUDOrbEmblem: View {
    let isListening: Bool

    var body: some View {
        if isListening {
            Image(systemName: "waveform")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.24))
        } else {
            Path { p in
                p.move(to: CGPoint(x: 2.5, y: 1.8))
                p.addLine(to: CGPoint(x: 13.4, y: 6.4))
                p.addLine(to: CGPoint(x: 8.6, y: 8.5))
                p.addLine(to: CGPoint(x: 6.2, y: 13.4))
                p.closeSubpath()
            }
            .fill(Color(red: 0.08, green: 0.16, blue: 0.28))
        }
    }
}

struct HUDStateUnit: View {
    let spec: HUDStateSpec

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                spec.outer.opacity(0.42),
                                spec.outer.opacity(0.18),
                                spec.outer.opacity(0.0)
                            ],
                            center: .center,
                            startRadius: 8,
                            endRadius: 30
                        )
                    )
                    .frame(width: 60, height: 60)

                ZStack {
                    ForEach(0..<5, id: \.self) { i in
                        let angle = Double(i) * (360.0 / 5.0) + spec.orbitAngle
                        let rad = angle * .pi / 180.0
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        spec.rim.opacity(0.92),
                                        spec.outer.opacity(0.88),
                                        spec.core.opacity(0.75)
                                    ],
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: 17
                                )
                            )
                            .frame(width: 24, height: 24)
                            .offset(x: CGFloat(cos(rad)) * 6.5, y: CGFloat(sin(rad)) * 6.5)
                    }
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    spec.rim.opacity(0.95),
                                    spec.outer.opacity(0.92),
                                    spec.core
                                ],
                                center: .topLeading,
                                startRadius: 3,
                                endRadius: 22
                            )
                        )
                        .frame(width: 30, height: 30)
                }
                .shadow(color: spec.core.opacity(0.32), radius: 8, y: 3)

                HUDOrbEmblem(isListening: spec.isListening)
                    .frame(width: 14, height: 14)
                    .shadow(color: Color.white.opacity(0.45), radius: 2, y: 0.5)
            }
            .frame(width: 56, height: 48)

            HStack(spacing: 8) {
                Text(spec.label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.95))
                        .frame(width: 19, height: 19)
                    RoundedRectangle(cornerRadius: 2.0, style: .continuous)
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.12))
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.leading, 11.5)
            .padding(.trailing, 5.5)
            .padding(.vertical, 4.5)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.16, green: 0.17, blue: 0.21),
                                Color(red: 0.09, green: 0.10, blue: 0.13)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
            )
            .shadow(color: Color.black.opacity(0.24), radius: 10, y: 4)
        }
    }
}

struct HUDShowcaseView: View {
    let states: [HUDStateSpec] = [
        HUDStateSpec(
            id: "listening",
            label: "Listening",
            isListening: true,
            orbitAngle: 12,
            outer: Color(red: 0.36, green: 0.78, blue: 1.0),
            core: Color(red: 0.16, green: 0.56, blue: 0.98),
            rim: Color(red: 0.78, green: 0.94, blue: 1.0)
        ),
        HUDStateSpec(
            id: "thinking",
            label: "Thinking",
            isListening: false,
            orbitAngle: 36,
            outer: Color(red: 0.48, green: 0.70, blue: 1.0),
            core: Color(red: 0.34, green: 0.52, blue: 0.98),
            rim: Color(red: 0.84, green: 0.90, blue: 1.0)
        ),
        HUDStateSpec(
            id: "working",
            label: "Working",
            isListening: false,
            orbitAngle: 64,
            outer: Color(red: 0.34, green: 0.76, blue: 1.0),
            core: Color(red: 0.14, green: 0.54, blue: 0.98),
            rim: Color(red: 0.80, green: 0.95, blue: 1.0)
        )
    ]

    var body: some View {
        HStack(spacing: 48) {
            ForEach(states) { state in
                HUDStateUnit(spec: state)
            }
        }
        .padding(.horizontal, 56)
        .padding(.vertical, 36)
        .background(Color.white)
    }
}

let outPath = CommandLine.arguments.dropFirst().first ?? "docs/hud-states.png"

try MainActor.assumeIsolated {
    _ = NSApplication.shared
    let renderer = ImageRenderer(content: HUDShowcaseView())
    renderer.scale = 3.0
    renderer.isOpaque = true

    guard let cgImage = renderer.cgImage else {
        fputs("Failed to render HUD preview image.\n", stderr)
        exit(1)
    }

    let outURL = URL(fileURLWithPath: outPath)
    try FileManager.default.createDirectory(
        at: outURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )

    guard let dest = CGImageDestinationCreateWithURL(
        outURL as CFURL,
        "public.png" as CFString,
        1,
        nil
    ) else {
        fputs("Failed to create PNG destination at \(outPath)\n", stderr)
        exit(1)
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    guard CGImageDestinationFinalize(dest) else {
        fputs("Failed to finalize PNG at \(outPath)\n", stderr)
        exit(1)
    }
    print("Generated \(outURL.path) (\(cgImage.width)x\(cgImage.height))")
}
