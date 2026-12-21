import Foundation
import Testing
@testable import Core

@Suite struct JSONValueTests {
    @Test func roundTripsPreservingUnknownKeys() throws {
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"id":1,"tags":[3],"monitored":true}"#.utf8))
        json["monitored"] = .bool(false)
        let encoded = try JSONEncoder().encode(json)
        let decoded = try JSONDecoder().decode([String: JSONValue].self, from: encoded)
        #expect(decoded["tags"] == .array([.number(3)]))
        #expect(decoded["monitored"] == .bool(false))
        #expect(decoded["id"] == .number(1))
    }

    @Test func nestedArrayMutation() throws {
        let source = #"{"seasons":[{"seasonNumber":0,"monitored":false},{"seasonNumber":1,"monitored":false}]}"#
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(source.utf8))
        json["seasons"]?[1]?["monitored"] = .bool(true)
        #expect(json["seasons"]?[0]?["monitored"] == .bool(false))
        #expect(json["seasons"]?[1]?["monitored"] == .bool(true))
        #expect(json["seasons"]?[1]?["seasonNumber"] == .number(1))
    }

    @Test func decodesNullAndNested() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"a":null,"b":{"c":"x"}}"#.utf8))
        #expect(json["a"] == .null)
        #expect(json["b"]?["c"] == .string("x"))
        #expect(json["missing"] == nil)
    }

    @Test func decodesIntoTypedModel() throws {
        struct Model: Decodable { let id: Int; let title: String }
        let json: JSONValue = .object(["id": .number(7), "title": .string("Show")])
        let model = try json.decode(Model.self)
        #expect(model.id == 7 && model.title == "Show")
    }

    @Test func outOfRangeIndexReturnsNil() {
        let json: JSONValue = .array([.number(1)])
        #expect(json[5] == nil)
    }
}
