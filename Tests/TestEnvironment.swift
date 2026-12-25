import AppKit

enum TestEnvironment {
    static let find = NSPasteboard.withUniqueName()
    static let primary = NSPasteboard.withUniqueName()
    static let clipboard = NSPasteboard.withUniqueName()
}

func prepareTests() throws {
    #if !BENCHMARK
        if CommandLine.arguments.dropFirst().elementsEqual(["--core"]) {
            try checkCore()
            exit(0)
        }
    #endif
    // The command-line test runner has no app bundle to register these fonts.
    let fonts = Bundle.main.bundleURL.appendingPathComponent("Fonts")
    for url in try FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil)
    where url.pathExtension == "ttf" {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    atexit {
        TestEnvironment.find.releaseGlobally()
        TestEnvironment.primary.releaseGlobally()
        TestEnvironment.clipboard.releaseGlobally()
    }
}
