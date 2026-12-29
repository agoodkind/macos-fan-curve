#!/usr/bin/env swift
//
//  main.swift
//  AuditMakeRun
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

func deploymentSteps(_ lines: [String]) throws -> [String] {
  guard lines.contains("SWIFT_RUN_CMD := $(MAKE) run-local"),
    lines.contains("run: override CONFIGURATION := Debug"),
    lines.contains("run: override SWIFT_BUILD_CMD := $(FANCURVE_DEV) compile --debug"),
    let start = lines.firstIndex(of: "run-local:")
  else {
    try fail("run-audit failed: make run must use the shared Debug build before deployment")
  }
  return lines.dropFirst(start + 1)
    .prefix { $0.isEmpty || $0.hasPrefix("\t") }
    .filter { !$0.isEmpty }
    .map { $0.trimmingCharacters(in: .whitespaces) }
}

do {
  let args = CommandLine.arguments.dropFirst()
  guard args.count == 1 else {
    try fail("usage: AuditMakeRun.swift MAKEFILE")
  }

  let makefile = args[args.startIndex]
  let contents = try String(contentsOfFile: makefile, encoding: .utf8)
  let lines = contents.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

  // `make run` builds the Debug app, which deploys to /Applications, and launches
  // that one canonical copy. It must not register login items by hand.
  let forbiddenTokens = ["install-app", "restart-agent", "sync-agent-plist", "launchctl", "pkill"]

  let steps = try deploymentSteps(lines)
  let body = steps.joined(separator: "\n")

  for token in forbiddenTokens where body.contains(token) {
    try fail("run-audit failed: make run must not reference '\(token)'")
  }

  let runAppSourceDefinition = lines.first { line in
    line.range(
      of:
        #"^RUN_APP_SOURCE\s*=\s*\$\(BUILD_DIR\)/Build/Products/Debug/\$\(APP_BUNDLE_NAME\)\.app\s*$"#,
      options: .regularExpression
    ) != nil
  }
  let deployment =
    #"@Scripts/DeployApp/main.swift "$(RUN_APP_SOURCE)" "$(INSTALL_APP_DEST)" "#
    + #""$(SWIFT_MK_BIN)" "$(CODE_SIGN_IDENTITY)" "$(DEVELOPMENT_TEAM)""#
  guard runAppSourceDefinition != nil, steps.contains(deployment)
  else {
    try fail(
      "run-audit failed: make run must deploy and verify the Debug build artifact atomically"
    )
  }

  guard body.contains(#"Scripts/TerminateAgentInstances/main.swift "$(AGENT_LABEL)""#) else {
    try fail(
      "run-audit failed: make run must restart the background agent by launchd label"
    )
  }

  guard body.contains(#"Scripts/TerminateAppInstances/main.swift "$(APP_BUNDLE_ID)""#) else {
    try fail(
      "run-audit failed: make run must terminate existing app UI processes by bundle identifier")
  }

  guard body.contains(#"open "$(INSTALL_APP_DEST)""#) else {
    try fail(
      #"run-audit failed: make run must launch the canonical app with open "$(INSTALL_APP_DEST)""#)
  }

  let expectedSteps = [
    #"@Scripts/RefreshIconCache/main.swift "$(RUN_APP_SOURCE)" "$(BUILD_DIR)/.app-icon.sha""#,
    #"@Scripts/TerminateAppInstances/main.swift "$(APP_BUNDLE_ID)""#,
    deployment,
    #"@Scripts/TerminateAgentInstances/main.swift "$(AGENT_LABEL)""#,
    #"@open "$(INSTALL_APP_DEST)""#,
  ]
  guard steps == expectedSteps else {
    try fail(
      "run-audit failed: make run must preserve the canonical gated build and deployment recipe"
    )
  }

  let installDestDefinition = lines.first { line in
    line.range(of: #"^INSTALL_APP_DEST\s*[?:]?=.*"#, options: .regularExpression) != nil
  }
  guard let installDest = installDestDefinition, installDest.contains("/Applications/") else {
    try fail("run-audit failed: INSTALL_APP_DEST must resolve under /Applications")
  }

  FileHandle.standardOutput.write(Data("run-audit: ok\n".utf8))
} catch let failure as Failure {
  FileHandle.standardError.write(Data((failure.description + "\n").utf8))
  exit(1)
} catch {
  FileHandle.standardError.write(Data(("run-audit failed: \(error)\n").utf8))
  exit(1)
}
