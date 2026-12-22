import SwiftUI

enum Porcelain {
    static let ink = Color(hex: 0x091849)
    static let blue = Color(hex: 0x073CF2)
    static let paper = LinearGradient(colors: [Color(hex: 0xF0F5FF), .white, Color(hex: 0xF5F7FF)], startPoint: .top, endPoint: .bottom)
    @MainActor static let panorama = asset("Porcelain")
    @MainActor static let cloud = asset("CloudEtching")
    // Filter the fine engraved lines before compositing at menu-bar sizes.
    @MainActor static let miniature: NSImage? = {
        guard let image = cloud, let data = image.tiffRepresentation,
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:80] as CFDictionary) else { return cloud }
        return NSImage(cgImage: cg, size: .zero)
    }()
    @MainActor private static func asset(_ name: String) -> NSImage? {
        if let path = Bundle.main.url(forResource:name, withExtension:"png") { return NSImage(contentsOf:path) }
        #if DEBUG
        return NSImage(contentsOf: URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../Resources/Brand/\(name).png").standardizedFileURL)
        #else
        return nil
        #endif
    }
}
