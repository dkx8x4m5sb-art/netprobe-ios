import XCTest
@testable import NetProbe

@MainActor
final class NodeCatalogTests: XCTestCase {
    func testValidInternationalOrCarrierEndpoints() {
        let node = SpeedNode(
            id: "valid",
            name: "Valid node",
            region: .carrier,
            carrier: "Test carrier",
            downloadURL: "https://example.com/large.bin",
            uploadURL: "https://example.com/upload",
            latencyURL: "https://example.com/ping",
            note: nil,
            builtin: false
        )

        XCTAssertTrue(node.hasValidEndpoints)
    }

    func testInvalidUploadEndpointIsRejectedByCatalog() {
        let catalog = NodeCatalog()
        catalog.removeAllCustom()
        let node = SpeedNode(
            id: "invalid-upload",
            name: "Invalid upload",
            region: .custom,
            carrier: "Custom",
            downloadURL: "https://example.com/large.bin",
            uploadURL: "ftp://example.com/upload",
            latencyURL: "https://example.com/ping",
            note: nil,
            builtin: false
        )

        XCTAssertFalse(catalog.addCustom(node))
        XCTAssertFalse(catalog.customNodes.contains { $0.id == node.id })
        XCTAssertEqual(catalog.lastError, "上传地址必须是有效的 http 或 https 地址")
    }

    func testJSONImportRejectsInvalidUploadEntry() throws {
        let catalog = NodeCatalog()
        catalog.removeAllCustom()
        let data = """
        [{
          "id": "invalid-json",
          "name": "Invalid JSON node",
          "region": "custom",
          "carrier": "Custom",
          "downloadURL": "https://example.com/large.bin",
          "uploadURL": "not-a-url",
          "latencyURL": "https://example.com/ping"
        }]
        """.data(using: .utf8)!

        XCTAssertThrowsError(try catalog.importJSON(data)) { error in
            XCTAssertTrue(error is NodeImportError)
        }
    }
}
