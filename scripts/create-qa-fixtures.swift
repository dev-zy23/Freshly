#!/usr/bin/env swift
// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum FixtureError: LocalizedError {
    case failed(String)
    var errorDescription: String? {
        switch self { case .failed(let text): return text }
    }
}

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    : packageRoot.appendingPathComponent(".build/QA素材库/收集箱", isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ context: CGContext, _ rect: CGRect, radius: CGFloat, fill: UInt32, alpha: CGFloat = 1) {
    context.setFillColor(color(fill, alpha: alpha))
    context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.fillPath()
}

func text(_ context: CGContext, _ value: String, at origin: CGPoint, size: CGFloat, fill: UInt32, weight: NSFont.Weight = .regular) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: NSColor(cgColor: color(fill)) ?? NSColor.labelColor
    ]
    (value as NSString).draw(at: origin, withAttributes: attributes)
    NSGraphicsContext.restoreGraphicsState()
}

func bitmap(width: Int, height: Int, transparent: Bool = false, draw: (CGContext) -> Void) throws -> CGImage {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw FixtureError.failed("无法创建 \(width) × \(height) 位图")
    }
    context.interpolationQuality = .high
    if !transparent { context.setFillColor(color(0xf5f2e9)); context.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
    draw(context)
    guard let image = context.makeImage() else { throw FixtureError.failed("无法生成测试图片") }
    return image
}

func save(_ image: CGImage, name: String, type: UTType = .png) throws {
    let destinationURL = output.appendingPathComponent(name)
    guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, type.identifier as CFString, 1, nil) else {
        throw FixtureError.failed("无法保存 \(name)")
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw FixtureError.failed("写入失败：\(name)") }
    print("\(name) · \(image.width) × \(image.height)")
}

func cardStudy(_ context: CGContext, width: Int, height: Int, title: String, subtitle: String) {
    let scale = CGFloat(width) / 1024
    context.scaleBy(x: scale, y: scale)
    let canvasHeight = CGFloat(height) / scale
    context.setFillColor(color(0xe7ecdf)); context.fill(CGRect(x: 0, y: 0, width: 1024, height: canvasHeight))
    rounded(context, CGRect(x: 84, y: canvasHeight * 0.12, width: 856, height: canvasHeight * 0.76), radius: 44, fill: 0xfaf9f2)
    text(context, "视觉素材 · 视觉样例", at: CGPoint(x: 130, y: canvasHeight * 0.80), size: 22, fill: 0x78906f)
    text(context, title, at: CGPoint(x: 130, y: canvasHeight * 0.68), size: 62, fill: 0x304b36, weight: .semibold)
    text(context, subtitle, at: CGPoint(x: 132, y: canvasHeight * 0.61), size: 24, fill: 0x7b8575)
    let cardHeight = min(125, canvasHeight * 0.13)
    for index in 0..<3 {
        let rect = CGRect(x: 130, y: canvasHeight * 0.24 + CGFloat(index) * (cardHeight + 16), width: 764, height: cardHeight)
        rounded(context, rect, radius: 20, fill: index == 1 ? 0xe8d9c3 : 0xe0e8d7)
        context.setFillColor(color(index == 1 ? 0xbd9264 : 0x749368))
        context.fillEllipse(in: CGRect(x: 158, y: rect.midY - 20, width: 40, height: 40))
        rounded(context, CGRect(x: 222, y: rect.midY + 9, width: 290, height: 12), radius: 6, fill: 0x6d8361)
        rounded(context, CGRect(x: 222, y: rect.midY - 15, width: 465, height: 8), radius: 4, fill: 0xb8c3aa)
    }
    text(context, "本地生成的 QA 文件 · 不含真实用户素材", at: CGPoint(x: 132, y: canvasHeight * 0.16), size: 18, fill: 0x86907d)
}

try autoreleasepool {
    let image = try bitmap(width: 4096, height: 4096) { context in
        cardStudy(context, width: 4096, height: 4096, title: "把灵感，好好收起来", subtitle: "4K 界面参考 · 大图预览与缩放")
    }
    try save(image, name: "01-4K界面参考.png")
}

try autoreleasepool {
    let image = try bitmap(width: 8192, height: 8192) { context in
        cardStudy(context, width: 8192, height: 8192, title: "看看每一个细节", subtitle: "8K 压力样例 · 按显示尺寸解码")
        context.setStrokeColor(color(0x9eac91, alpha: 0.45)); context.setLineWidth(0.7)
        for x in stride(from: CGFloat(110), through: 910, by: 20) {
            context.move(to: CGPoint(x: x, y: 145)); context.addLine(to: CGPoint(x: x, y: 180))
        }
        context.strokePath()
    }
    try save(image, name: "02-8K细节检查.png")
}

try autoreleasepool {
    let image = try bitmap(width: 1600, height: 1200, transparent: true) { context in
        context.scaleBy(x: 2, y: 2)
        rounded(context, CGRect(x: 278, y: 80, width: 244, height: 190), radius: 45, fill: 0xb57f58)
        context.setStrokeColor(color(0x506c49)); context.setLineWidth(14)
        context.move(to: CGPoint(x: 400, y: 245)); context.addCurve(to: CGPoint(x: 383, y: 480), control1: CGPoint(x: 450, y: 335), control2: CGPoint(x: 320, y: 405)); context.strokePath()
        context.setFillColor(color(0x7e9568))
        context.fillEllipse(in: CGRect(x: 230, y: 295, width: 185, height: 115))
        context.setFillColor(color(0x4f704f))
        context.fillEllipse(in: CGRect(x: 375, y: 405, width: 190, height: 115))
        context.setFillColor(color(0xa6b17e, alpha: 0.75))
        context.fillEllipse(in: CGRect(x: 402, y: 305, width: 140, height: 95))
    }
    try save(image, name: "03-透明植物插画.png")
}

let svg = """
<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600" viewBox="0 0 600 600">
  <rect x="60" y="60" width="480" height="480" rx="112" fill="#dfe8d5"/>
  <path d="M210 180h180v245H210z" fill="#faf9f0" stroke="#52714e" stroke-width="12" stroke-linejoin="round"/>
  <path d="M250 245h100M250 290h100M250 335h65" fill="none" stroke="#7e9568" stroke-width="15" stroke-linecap="round"/>
  <circle cx="396" cy="407" r="65" fill="#52714e"/>
  <path d="m369 406 18 19 34-39" fill="none" stroke="#fff" stroke-width="13" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
"""
try Data(svg.utf8).write(to: output.appendingPathComponent("04-矢量阅读图标.svg"), options: .atomic)
print("04-矢量阅读图标.svg · 600 × 600")

try autoreleasepool {
    let width = 1170, height = 8000
    let image = try bitmap(width: width, height: height) { context in
        context.setFillColor(color(0xf7f6ef)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        text(context, "习惯 App · 页面长截图", at: CGPoint(x: 75, y: 7800), size: 54, fill: 0x334b36, weight: .semibold)
        text(context, "滚动阅读，保持文字清晰", at: CGPoint(x: 78, y: 7720), size: 29, fill: 0x7c8973)
        for index in 0..<18 {
            let y = CGFloat(7250 - index * 385)
            rounded(context, CGRect(x: 65, y: y, width: 1040, height: 330), radius: 30, fill: index % 3 == 0 ? 0xe3ebdb : 0xffffff)
            text(context, String(format: "%02d", index + 1), at: CGPoint(x: 105, y: y + 230), size: 32, fill: 0x67815d, weight: .medium)
            text(context, "慢慢收集，随时回来看看", at: CGPoint(x: 185, y: y + 230), size: 34, fill: 0x344f38, weight: .medium)
            for line in 0..<4 {
                rounded(context, CGRect(x: 105, y: y + 170 - CGFloat(line * 34), width: CGFloat(910 - (line % 2) * 125), height: 12), radius: 6, fill: 0xc8d1be)
            }
        }
    }
    try save(image, name: "05-长截图阅读.png")
}

try autoreleasepool {
    let image = try bitmap(width: 1600, height: 1000) { context in
        cardStudy(context, width: 1600, height: 1000, title: "一张横向参考图", subtitle: "JPG · 适合窗口与连续翻图")
    }
    try save(image, name: "06-横向卡片参考.jpg", type: .jpeg)
}

let gifURL = output.appendingPathComponent("07-三帧加载动效.gif")
guard let gif = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, 3, nil) else { throw FixtureError.failed("无法创建 GIF") }
CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for frame in 0..<3 {
    try autoreleasepool {
        let image = try bitmap(width: 640, height: 480) { context in
            context.setFillColor(color(0xe3eadb)); context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
            text(context, "加载中的小节奏", at: CGPoint(x: 165, y: 350), size: 30, fill: 0x39543b, weight: .medium)
            for dot in 0..<3 {
                context.setFillColor(color(dot == frame ? 0x52744d : 0xbac9ae))
                let radius: CGFloat = dot == frame ? 32 : 24
                context.fillEllipse(in: CGRect(x: CGFloat(205 + dot * 115) - radius, y: 205 - radius, width: radius * 2, height: radius * 2))
            }
            text(context, "GIF 动画 · 第 \(frame + 1) 帧", at: CGPoint(x: 205, y: 80), size: 20, fill: 0x718568)
        }
        CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.4, kCGImagePropertyGIFUnclampedDelayTime: 0.4]] as CFDictionary)
    }
}
guard CGImageDestinationFinalize(gif) else { throw FixtureError.failed("GIF 写入失败") }
print("07-三帧加载动效.gif · 640 × 480 · 3 帧")

func createMovie() throws {
    let movieURL = output.appendingPathComponent("08-两秒界面转场.mp4")
    if FileManager.default.fileExists(atPath: movieURL.path) { try FileManager.default.removeItem(at: movieURL) }
    let width = 1280, height = 720
    let writer = try AVAssetWriter(outputURL: movieURL, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel]
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ])
    guard writer.canAdd(input) else { throw FixtureError.failed("H264 写入器不可用") }
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? FixtureError.failed("无法开始视频写入") }
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<60 {
        let deadline = Date().addingTimeInterval(10)
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing, Date() < deadline else { throw writer.error ?? FixtureError.failed("视频写入等待超时") }
            Thread.sleep(forTimeInterval: 0.005)
        }
        try autoreleasepool {
            var optionalBuffer: CVPixelBuffer?
            let result = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &optionalBuffer)
            guard result == kCVReturnSuccess, let buffer = optionalBuffer else { throw FixtureError.failed("无法分配视频帧") }
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { throw FixtureError.failed("无法绘制视频帧") }
            context.setFillColor(color(0xe5ecdc)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            rounded(context, CGRect(x: 110, y: 85, width: 1060, height: 550), radius: 36, fill: 0xfbfaf4)
            text(context, "视觉素材 · 视频预览", at: CGPoint(x: 170, y: 540), size: 42, fill: 0x36533b, weight: .semibold)
            text(context, "720p H264 / 2 秒 / 无音频", at: CGPoint(x: 175, y: 480), size: 24, fill: 0x7a8b72)
            let progress = CGFloat(frame) / 59
            rounded(context, CGRect(x: 175, y: 170, width: 925, height: 17), radius: 8, fill: 0xdbe4d1)
            rounded(context, CGRect(x: 175, y: 170, width: max(17, 925 * progress), height: 17), radius: 8, fill: 0x52774b)
            context.setFillColor(color(0x6c8c5e))
            context.fillEllipse(in: CGRect(x: 190 + 740 * progress, y: 275, width: 120, height: 120))
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)) else { throw writer.error ?? FixtureError.failed("无法追加视频帧") }
        }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
    let completed = DispatchSemaphore(value: 0)
    writer.finishWriting { completed.signal() }
    guard completed.wait(timeout: .now() + 20) == .success, writer.status == .completed else {
        throw writer.error ?? FixtureError.failed("视频写入未完成")
    }
    print("08-两秒界面转场.mp4 · 1280 × 720 · H264 · 2 秒")
}

try createMovie()
print("QA 素材目录：\(output.path)")
