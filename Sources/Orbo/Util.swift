import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum Theme {
    static let bg = Color(hex: 0x02030D)
    static let deep = Color(hex: 0x0B0F35)
    static let surface = Color(hex: 0x10165A)
    static let accent = Color(hex: 0x4658F0)
    static let light = Color(hex: 0x8FA6FF)
    static let text = Color(hex: 0xDFE6FF)
}

extension KeyedDecodingContainer {
    func lenientString(_ key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) { return String(d) }
        return nil
    }
    func lenientInt(_ key: Key) -> Int? {
        if let i = try? decode(Int.self, forKey: key) { return i }
        if let s = try? decode(String.self, forKey: key) { return Int(s) }
        return nil
    }
}

struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

enum Net {
    static func data(_ s: String, headers: [String: String] = [:], timeout: TimeInterval = 15) async throws -> Data {
        guard let u = URL(string: s) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.timeoutInterval = timeout
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw URLError(.badServerResponse) }
        return d
    }
    static func post(_ s: String, json: [String: Any], headers: [String: String] = [:], timeout: TimeInterval = 30, method: String = "POST") async throws -> (Int, Data) {
        guard let u = URL(string: s) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.timeoutInterval = timeout
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }
}

actor ResponseCache {
    static let shared = ResponseCache()
    private var store: [String: Data] = [:]
    func get(_ k: String) -> Data? { store[k] }
    func set(_ k: String, _ d: Data) { store[k] = d }
    func clear() { store.removeAll() }
}

extension String {
    /// Metahub serves bigger renditions under /big/.
    var hiRes: String { replacingOccurrences(of: "/medium/", with: "/big/").replacingOccurrences(of: "/small/", with: "/big/") }
}
