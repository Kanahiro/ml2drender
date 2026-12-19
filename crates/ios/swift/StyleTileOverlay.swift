// Draws a MapLibre style into MapKit with Ml2drender.xcframework (`pnpm build:ios`). Add the
// XCFramework and this file to an app target, then:
//
//     let overlay = try StyleTileOverlay(style: styleJSON)
//     mapView.addOverlay(overlay, level: .aboveLabels)
//     mapView.isRotateEnabled = false  // MapKit turns the tiles, labels included
//     mapView.isPitchEnabled = false
//
// and return `MKTileOverlayRenderer(tileOverlay:)` from `mapView(_:rendererFor:)`.

import Foundation
import MapKit
import Ml2drenderFFI

struct Ml2drenderError: Error {
    let message: String
    static func last() -> Self { Self(message: String(cString: ml2d_last_error())) }
}

/// One renderer shared by all tiles: tile requests overlap while they fetch, and each
/// one's tiles are kept until it has drawn (tickets).
actor StyleRenderer {
    private let handle: OpaquePointer
    private var lastTicket: UInt64 = 0
    private var inFlight = Set<UInt64>()

    init(style: Data) throws {
        let handle = style.withUnsafeBytes {
            ml2d_renderer_new($0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        guard let handle else { throw Ml2drenderError.last() }
        self.handle = handle
    }

    deinit { ml2d_renderer_free(handle) }

    /// PNG of XYZ tile z/x/y of `tileSize` points at `scale` pixels per point.
    func tile(z: Int, x: Int, y: Int, tileSize: Int, scale: Double) async throws -> Data {
        lastTicket += 1
        let ticket = lastTicket
        inFlight.insert(ticket)
        defer { inFlight.remove(ticket) }
        // Another tile may move the camera while this one awaits fetches: set it before each step.
        let setTile = { ml2d_renderer_set_tile(self.handle, UInt8(z), UInt32(x), UInt32(y), UInt32(tileSize), scale) }
        while true {
            setTile()
            ml2d_renderer_set_ticket(handle, ticket)
            let urls = try take(ml2d_renderer_needs(handle)).split(separator: UInt8(ascii: "\n")).map { String(decoding: $0, as: UTF8.self) }
            if urls.isEmpty { break }
            let fetched = try await Self.fetchAll(urls)
            ml2d_renderer_set_ticket(handle, ticket)
            for (url, data) in fetched { provide(url, data) }
        }
        setTile()
        let rgba = try take(ml2d_renderer_render(handle, inFlight.min() ?? ticket))
        let side = UInt32((Double(tileSize) * scale).rounded())
        return try rgba.withUnsafeBytes { try take(ml2d_encode_png($0.bindMemory(to: UInt8.self).baseAddress, $0.count, side, side)) }
    }

    private func provide(_ url: String, _ data: Data?) {
        let u = Array(url.utf8)
        guard let data else { return ml2d_renderer_provide(handle, u, u.count, nil, 0, false) }
        data.withUnsafeBytes { ml2d_renderer_provide(handle, u, u.count, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, true) }
    }

    private func take(_ b: Ml2dBytes) throws -> Data {
        guard let ptr = b.ptr else { throw Ml2drenderError.last() }
        defer { ml2d_bytes_free(b) }
        return Data(bytes: ptr, count: b.len)
    }

    /// Fetches in parallel (URLSession's cache keeps them); a 404 is missing, other failures throw.
    private static func fetchAll(_ urls: [String]) async throws -> [(String, Data?)] {
        try await withThrowingTaskGroup(of: (String, Data?).self) { group in
            for url in urls { group.addTask { (url, try await fetch(url)) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
    }

    private static func fetch(_ string: String) async throws -> Data? {
        guard let url = URL(string: string) else { return nil }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { return data }
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw Ml2drenderError(message: "HTTP \(status): \(string)") }
        return data
    }
}

final class StyleTileOverlay: MKTileOverlay {
    private let renderer: StyleRenderer

    init(style: Data) throws {
        renderer = try StyleRenderer(style: style)
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let size = Int(tileSize.width)
        Task {
            do {
                let png = try await renderer.tile(z: path.z, x: path.x, y: path.y, tileSize: size, scale: Double(path.contentScaleFactor))
                result(png, nil)
            } catch {
                result(nil, error)
            }
        }
    }
}
