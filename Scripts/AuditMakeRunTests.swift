#!/usr/bin/env swift
import Foundation

struct Failure: Error, CustomStringConvertible {
  let description: String
}

struct AuditResult {
  let status: Int32
  let standardError: String
}

func fail(_ message: String) throws -> Never {
  throw Failure(description: message)
}

func runAudit(scriptPath: String, makefile: String) throws -> AuditResult {
  let fileManager = FileManager.default
  let temporaryDirectory = fileManager.temporaryDirectory
    .appendingPathComponent("audit-make-run-\(UUID().uuidString)", isDirectory: true)
  try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
  defer {
    try? fileManager.removeItem(at: temporaryDirectory)
  }

  let makefileURL = temporaryDirectory.appendingPathComponent("Makefile")
  try makefile.write(to: makefileURL, atomically: true, encoding: .utf8)

  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = ["swift", scriptPath, makefileURL.path]

  let standardError = Pipe()
  process.standardOutput = standardError
  process.standardError = standardError

  try process.run()
  let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  let errorText = String(decoding: errorData, as: UTF8.self)
  return AuditResult(status: process.terminationStatus, standardError: errorText)
}

func requireRejection(
  _ name: String,
  scriptPath: String,
  makefile: String,
  expectedError: String
) throws {
  let result = try runAudit(scriptPath: scriptPath, makefile: makefile)
  guard result.status != 0 else {
    try fail("AuditMakeRunTests failed: \(name) was accepted")
  }
  guard result.standardError.contains(expectedError) else {
    try fail(
      "AuditMakeRunTests failed: \(name) exited \(result.status) with unexpected error: \(result.standardError)"
    )
  }
}

func requireAcceptance(_ name: String, scriptPath: String, makefile: String) throws {
  let result = try runAudit(scriptPath: scriptPath, makefile: makefile)
  guard result.status == 0 else {
    try fail("AuditMakeRunTests failed: \(name) exited \(result.status): \(result.standardError)")
  }
}

do {
  let arguments = CommandLine.arguments.dropFirst()
  guard arguments.count == 1 else {
    try fail("usage: AuditMakeRunTests.swift AUDIT_SCRIPT")
  }

  let scriptPath = URL(fileURLWithPath: arguments[arguments.startIndex]).standardizedFileURL.path
  let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)
  try requireAcceptance("canonical make run", scriptPath: scriptPath, makefile: makefile)
  let gatedBuildError = "make run must use the shared Debug build"
  let debugAppSourceError = "make run must deploy and verify the Debug build artifact atomically"
  let recipeError = "make run must preserve the canonical gated build and deployment recipe"
  let restart = #"@Scripts/TerminateAgentInstances/main.swift "$(AGENT_LABEL)""#
  let cases = [
    ("CONFIGURATION := Debug", "CONFIGURATION := Release", gatedBuildError),
    ("compile --debug", "compile --release-assets", gatedBuildError),
    ("$(MAKE) run-local", "$(MAKE) install-app", gatedBuildError),
    ("$(RUN_APP_SOURCE)", "$(APP_DEST)", debugAppSourceError),
    (
      "Build/Products/Debug/$(APP_BUNDLE_NAME)", "Build/Products/Release/$(APP_BUNDLE_NAME)",
      debugAppSourceError
    ),
    (restart, "", "make run must restart the background agent by launchd label"),
    (restart, "launchctl kickstart", "make run must not reference 'launchctl'"),
    ("run-local:\n", "run-local:\n\t$(MAKE) app-local\n", recipeError),
    ("run-local:\n", "run-local:\n\t@true\n", recipeError),
    (restart, restart + "; $(MAKE) build", recipeError),
  ]
  for (original, replacement, error) in cases {
    try requireRejection(
      "replacing \(original) with \(replacement)",
      scriptPath: scriptPath,
      makefile: makefile.replacingOccurrences(of: original, with: replacement),
      expectedError: error
    )
  }
  print("AuditMakeRunTests: ok")
} catch let failure as Failure {
  FileHandle.standardError.write(Data((failure.description + "\n").utf8))
  exit(1)
} catch {
  FileHandle.standardError.write(Data(("AuditMakeRunTests failed: \(error)\n").utf8))
  exit(1)
}
