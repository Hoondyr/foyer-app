import Foundation

/// A string enum that decodes unrecognized values as `.unknown` instead of failing,
/// so new server-side states never break a whole list.
public protocol LenientEnum: RawRepresentable, Decodable, Sendable where RawValue == String {
    static var unknown: Self { get }
}

extension LenientEnum {
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .unknown
    }
}
