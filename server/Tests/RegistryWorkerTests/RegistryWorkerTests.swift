import ArgumentParser
import Testing
@testable import RegistryWorker

struct RegistryWorkerTests {
    @Test func collectionRequiresExplicitAgeAndWriterFencing() throws {
        #expect(try RegistryWorkerMain.parseAsRoot([]) is RegistryWorkerMain)
        for arguments in [[], ["--writers-fenced"], ["--minimum-age-hours", "24"],
                          ["--minimum-age-hours", "0", "--writers-fenced"],
                          ["--minimum-age-hours", "-1", "--writers-fenced"],
                          ["--minimum-age-hours", "nan", "--writers-fenced"],
                          ["--minimum-age-hours", "inf", "--writers-fenced"],
                          ["--minimum-age-hours", "1e308", "--writers-fenced"]] {
            #expect(throws: (any Error).self) { try RegistryWorkerMain.parseAsRoot(["gc"] + arguments) }
        }
        let command = try #require(try RegistryWorkerMain.parseAsRoot(["gc", "--minimum-age-hours", "24", "--writers-fenced"]) as? CollectArtifacts)
        #expect(command.minimumAgeHours == 24)
        #expect(command.writersFenced)
    }
}
