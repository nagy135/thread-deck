import AppKit

// A closed pipe to the t3 command must not end the app.
signal(SIGPIPE, SIG_IGN)

let arguments = Array(CommandLine.arguments.dropFirst())
let request: String?
switch arguments {
case ["status"], ["show"]: request = arguments[0]
case _ where arguments.count == 2 && arguments[0] == "run": request = "run " + arguments[1]
case []: request = nil
default:
  print("Usage: thread-deck status | show | run <action name>")
  exit(["--help", "-h"].contains(arguments[0]) ? 0 : 1)
}

do {
  if let request {
    print(try Control.send(request))
    exit(0)
  }
  guard Bundle.main.bundleIdentifier != nil else {
    throw Failure("Run ./scripts/install.sh, then open Thread Deck from Applications.")
  }
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(1)
}

MainActor.assumeIsolated {
  let app = NSApplication.shared
  let delegate = App()
  app.delegate = delegate
  app.setActivationPolicy(.accessory)
  withExtendedLifetime(delegate) { app.run() }
}
