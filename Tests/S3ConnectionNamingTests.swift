import XCTest
@testable import FreeMount

final class S3ConnectionNamingTests: XCTestCase {
    func testSuggestedNamesFollowProviderAndAvoidDuplicates() {
        XCTAssertEqual(S3ConnectionForm.suggestedName(provider: .cloudflare, current: "S3-compatible", isCustom: false, existingNames: []), "Cloudflare R2")
        XCTAssertEqual(S3ConnectionForm.suggestedName(provider: .neon, current: "Cloudflare R2", isCustom: false, existingNames: ["Neon", "neon 2"]), "Neon 3")
        XCTAssertEqual(S3ConnectionForm.suggestedName(provider: .other, current: "Neon", isCustom: false, existingNames: []), "S3-compatible")
    }

    func testCustomNameIsPreservedWhenProviderChanges() {
        XCTAssertEqual(S3ConnectionForm.suggestedName(provider: .neon, current: "My archive", isCustom: true, existingNames: []), "My archive")
        XCTAssertEqual(S3ConnectionForm.suggestedName(provider: .aws, current: "S3-compatible", isCustom: true, existingNames: []), "S3-compatible")
    }
}
