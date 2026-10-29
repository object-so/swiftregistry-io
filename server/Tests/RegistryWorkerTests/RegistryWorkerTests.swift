import ArgumentParser
import XCTest
@testable import RegistryWorker

final class RegistryWorkerTests: XCTestCase {
    func testCollectionRequiresExplicitAgeAndWriterFencing() throws {
        XCTAssertTrue(try RegistryWorkerMain.parseAsRoot([]) is RegistryWorkerMain)
        for arguments in [[], ["--writers-fenced"], ["--minimum-age-hours", "24"],
                          ["--minimum-age-hours", "0", "--writers-fenced"],
                          ["--minimum-age-hours", "-1", "--writers-fenced"],
                          ["--minimum-age-hours", "nan", "--writers-fenced"],
                          ["--minimum-age-hours", "inf", "--writers-fenced"],
                          ["--minimum-age-hours", "1e308", "--writers-fenced"]] {
            XCTAssertThrowsError(try RegistryWorkerMain.parseAsRoot(["gc"] + arguments))
        }
        let command = try XCTUnwrap(RegistryWorkerMain.parseAsRoot(["gc", "--minimum-age-hours", "24", "--writers-fenced"]) as? CollectArtifacts)
        XCTAssertEqual(command.minimumAgeHours, 24)
        XCTAssertTrue(command.writersFenced)
    }
}
