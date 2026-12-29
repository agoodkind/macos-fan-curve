#!/usr/bin/env swift
//
//  main.swift
//  TerminateAppInstances
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-12-27.
//  Copyright © 2026, all rights reserved.
//

import AppKit
import Foundation

enum Output {
  static func info(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
  }
}

// MARK: - Failure

struct Failure: Error, CustomStringConvertible {
  let description: String
}

func fail(_ message: String) throws -> Never {
  throw Failure(description: message)
}

do {
  let args = CommandLine.arguments.dropFirst()
  guard args.count == 1 else {
    try fail("usage: TerminateAppInstances.swift BUNDLE_ID")
  }

  let bundleIdentifier = args[args.startIndex]
  let applications = NSRunningApplication.runningApplications(
    withBundleIdentifier: bundleIdentifier)
  guard !applications.isEmpty else {
    Output.info("terminate-app-instances: no running app for \(bundleIdentifier)")
    exit(0)
  }

  for application in applications {
    _ = application.terminate()
  }

  let timeout: TimeInterval = 5
  let interval: TimeInterval = 0.1
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline, applications.contains(where: { !$0.isTerminated }) {
    _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(interval))
  }

  let remainingApplications = applications.filter { !$0.isTerminated }
  for application in remainingApplications {
    _ = application.forceTerminate()
  }

  Output.info(
    "terminate-app-instances: terminated=\(applications.count - remainingApplications.count) forced=\(remainingApplications.count)"
  )
} catch let failure as Failure {
  FileHandle.standardError.write(Data((failure.description + "\n").utf8))
  exit(1)
} catch {
  FileHandle.standardError.write(Data(("terminate-app-instances failed: \(error)\n").utf8))
  exit(1)
}
