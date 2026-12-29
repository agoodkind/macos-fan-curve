#!/usr/bin/env swift
//
//  main.swift
//  AuditLaunchAgent
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-12-27.
//  Copyright © 2026, all rights reserved.
//

import Foundation

struct Failure: Error, CustomStringConvertible {
  let description: String
}

func fail(_ message: String) throws -> Never {
  throw Failure(description: message)
}

do {
  let args = CommandLine.arguments.dropFirst()
  let argumentCount = 4
  guard args.count == argumentCount else {
    try fail("usage: AuditLaunchAgent.swift APP_PATH PLIST_NAME BUNDLE_PROGRAM AGENT_LABEL")
  }

  let appPath = args[args.startIndex]
  let plistName = args[args.index(args.startIndex, offsetBy: 1)]
  let expectedBundleProgram = args[args.index(before: args.index(before: args.endIndex))]
  let expectedLabel = args[args.index(before: args.endIndex)]

  let fileManager = FileManager.default
  let plistPath = "\(appPath)/Contents/Library/LaunchAgents/\(plistName)"
  let agentPath = "\(appPath)/\(expectedBundleProgram)"

  var isDirectory: ObjCBool = false
  guard fileManager.fileExists(atPath: appPath, isDirectory: &isDirectory), isDirectory.boolValue
  else {
    try fail("launch-agent-audit failed: app bundle does not exist: \(appPath)")
  }

  guard fileManager.fileExists(atPath: plistPath) else {
    try fail("launch-agent-audit failed: bundled launch agent plist missing: \(plistPath)")
  }

  guard fileManager.isExecutableFile(atPath: agentPath) else {
    try fail(
      "launch-agent-audit failed: bundled agent executable missing or not executable: \(agentPath)")
  }

  let plistData = try Data(contentsOf: URL(fileURLWithPath: plistPath))
  struct LaunchAgent: Decodable {
    let label: String
    let bundleProgram: String
    let processType: String?

    enum CodingKeys: String, CodingKey {
      case label = "Label"
      case bundleProgram = "BundleProgram"
      case processType = "ProcessType"
    }
  }
  let plist = try PropertyListDecoder().decode(LaunchAgent.self, from: plistData)
  let actualLabel = plist.label
  let actualBundleProgram = plist.bundleProgram

  guard actualLabel == expectedLabel else {
    try fail("launch-agent-audit failed: Label is '\(actualLabel)', expected '\(expectedLabel)'")
  }

  guard actualBundleProgram == expectedBundleProgram else {
    try fail(
      "launch-agent-audit failed: BundleProgram is '\(actualBundleProgram)', expected '\(expectedBundleProgram)'"
    )
  }

  guard actualBundleProgram == "Contents/MacOS/FanCurveAgent" else {
    try fail("launch-agent-audit failed: BundleProgram must preserve exact executable casing")
  }

  // launchd derives the agent's default quality of service from ProcessType,
  // and Swift concurrency inherits it, so a Background job runs its tick work
  // on the throttled background pool. Measured on Mac17,7: the tick took 148
  // seconds at load average 101 with the fans unchanged throughout, against
  // 1.4 seconds at load 161 once the job was no longer Background. Fan
  // control has to run when the machine is busy, which is when Background
  // loses the CPU, so the classification is required and cannot be
  // Background.
  let forbiddenProcessTypes: Set<String> = ["Background"]
  guard let actualProcessType = plist.processType else {
    try fail(
      "launch-agent-audit failed: set ProcessType in \(plistPath) to avoid launchd throttling"
    )
  }
  guard !forbiddenProcessTypes.contains(actualProcessType) else {
    try fail(
      "launch-agent-audit failed: ProcessType is '\(actualProcessType)', which launchd throttles under CPU contention and which stalled the tick loop for minutes"
    )
  }

  FileHandle.standardOutput.write(Data("launch-agent-audit: ok\n".utf8))
} catch let failure as Failure {
  FileHandle.standardError.write(Data((failure.description + "\n").utf8))
  exit(1)
} catch {
  FileHandle.standardError.write(Data(("launch-agent-audit failed: \(error)\n").utf8))
  exit(1)
}
