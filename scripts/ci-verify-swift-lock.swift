import Foundation

func verify(_ original: [String: Any], _ resolved: [String: Any]) throws {
    func reject() -> NSError { NSError(domain: "Resolved dependencies differ from scanned pins", code: 1) }
    guard let sourcePins = original["pins"] as? [[String: Any]], !sourcePins.isEmpty,
          let targetPins = resolved["pins"] as? [[String: Any]], !targetPins.isEmpty else { throw reject() }
    var source = [String: NSDictionary]()
    for pin in sourcePins {
        guard let identity = pin["identity"] as? String, !identity.isEmpty, source[identity] == nil else { throw reject() }
        source[identity] = pin as NSDictionary
    }
    var seen = Set<String>()
    for pin in targetPins {
        guard let identity = pin["identity"] as? String, seen.insert(identity).inserted,
              let expected = source[identity], expected.isEqual(pin as NSDictionary) else { throw reject() }
    }
    var before = original
    var after = resolved
    for key in ["pins", "originHash"] {
        before.removeValue(forKey: key)
        after.removeValue(forKey: key)
    }
    guard NSDictionary(dictionary: before).isEqual(NSDictionary(dictionary: after)) else { throw reject() }
}

do {
    if CommandLine.arguments.dropFirst() == ["--self-test"] {
        let pin: [String: Any] = ["identity": "dependency", "state": ["version": "1.0.0", "revision": "original"]]
        let source: [String: Any] = ["version": 3, "originHash": "source", "pins": [pin, ["identity": "inactive"]]]
        try verify(source, source)
        try verify(source, ["version": 3, "originHash": "linux", "pins": [pin]])
        for rejected: [String: Any] in [
            ["version": 3, "pins": []],
            ["version": 3, "pins": [["identity": "new"]]],
            ["version": 3, "pins": [["identity": "dependency", "state": ["version": "2.0.0", "revision": "original"]]]],
            ["version": 3, "pins": [["identity": "dependency", "state": ["version": "1.0.0", "revision": "changed"]]]],
            ["version": 3, "pins": [pin, pin]],
            ["version": 4, "pins": [pin]],
        ] {
            var failed = false
            do { try verify(source, rejected) } catch { failed = true }
            guard failed else { throw NSError(domain: "Lock verifier self-test failed", code: 1) }
        }
        print("Swift lock verifier: 8 checks passed")
    } else {
        guard CommandLine.arguments.count == 3 else { throw NSError(domain: "Expected original and resolved locks", code: 1) }
        let locks = try CommandLine.arguments.dropFirst().map { path -> [String: Any] in
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "Invalid lock object", code: 1)
            }
            return object
        }
        try verify(locks[0], locks[1])
        print("Resolved Swift pins are unchanged members of the scanned lock")
    }
} catch {
    fputs("Swift lock verification failed\n", stderr)
    exit(1)
}
