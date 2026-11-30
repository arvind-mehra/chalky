import AppKit

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    #if DEBUG || CHALKY_TESTS
    if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
        _ = NSApplication.shared
        SelfTest.run(output: args[i + 1])
        SelfTestRewind.run(dir: (args[i + 1] as NSString).deletingLastPathComponent)
        SelfTestHaptics.run()
        SelfTestChalk.run(dir: (args[i + 1] as NSString).deletingLastPathComponent)
        SelfTestCache.run()
        exit(0)
    }
    if args.contains("--profile") {
        _ = NSApplication.shared
        SelfTestProfile.run()
        exit(0)
    }
    #endif
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
