#!/usr/bin/env swift
//
//  main.swift
//  RefreshIconCache
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-12-27.
//  Copyright © 2026, all rights reserved.
//

import CryptoKit
import Foundation

struct Failure: Error, CustomStringConvertible {
  let description: String
}

func fail(_ message: String) throws -> Never {
  throw Failure(description: message)
}

// MARK: - Output

enum Output {
  static func error(_ message: String) {
    info("error: \(message)")
  }

  static func info(_ message: String) {
    FileHandle.standardError.write(Data("RefreshIconCache: \(message)\n".utf8))
  }
}

func refresh(_ executable: String, _ arguments: [String]) throws {
  Output.info("command=\(executable) state=started")
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  try process.run()
  process.waitUntilExit()
  if process.terminationStatus != 0 {
    Output.info(
      "command=\(executable) status=\(process.terminationStatus) recovery=continue-refresh")
  }
}

func sha1Hex(of url: URL) throws -> String {
  let data = try Data(contentsOf: url)
  let digest = Insecure.SHA1.hash(data: data)
  return digest.map { String(format: "%02x", $0) }.joined()
}

do {
  let args = Array(CommandLine.arguments.dropFirst())
  let argumentCount = 2
  guard args.count == argumentCount else {
    try fail("usage: RefreshIconCache.swift <app-bundle-path> <hash-stamp-path>")
  }

  let appBundle = args[0]
  let stampPath = args[1]
  let iconPath = "\(appBundle)/Contents/Resources/AppIcon.icns"
  let fileManager = FileManager.default

  var isDirectory: ObjCBool = false
  guard fileManager.fileExists(atPath: appBundle, isDirectory: &isDirectory), isDirectory.boolValue
  else {
    try fail("missing app bundle: \(appBundle)")
  }

  guard fileManager.fileExists(atPath: iconPath) else {
    try fail("missing app icon: \(iconPath)")
  }

  try fileManager.createDirectory(
    at: URL(fileURLWithPath: stampPath).deletingLastPathComponent(),
    withIntermediateDirectories: true
  )

  let currentHash = try sha1Hex(of: URL(fileURLWithPath: iconPath))
  var previousHash = ""
  if fileManager.fileExists(atPath: stampPath) {
    previousHash = try String(contentsOfFile: stampPath, encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  guard currentHash != previousHash else {
    Output.info("app icon unchanged; skipping icon cache refresh")
    exit(0)
  }

  try (currentHash + "\n").write(toFile: stampPath, atomically: true, encoding: .utf8)
  Output.info("app icon changed; refreshing macOS icon caches")

  try refresh("/usr/bin/qlmanage", ["-r", "cache"])
  try refresh("/usr/bin/killall", ["Dock", "Finder", "iconservicesagent", "iconservicesd"])

  let cachesURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
  do {
    let entries = try fileManager.contentsOfDirectory(atPath: cachesURL.path)
    for entry in entries
    where entry.hasPrefix("com.apple.iconservices") || entry == "com.apple.dock.iconcache" {
      try fileManager.removeItem(at: cachesURL.appendingPathComponent(entry))
    }
  } catch {
    Output.error("cleanup failed: \(error). Continuing with registration.")
  }

  try fileManager.setAttributes(
    [.modificationDate: Date()],
    ofItemAtPath: appBundle
  )
  try refresh(
    "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
    ["-f", appBundle]
  )
} catch let failure as Failure {
  FileHandle.standardError.write(Data((failure.description + "\n").utf8))
  exit(1)
} catch {
  FileHandle.standardError.write(Data(("RefreshIconCache failed: \(error)\n").utf8))
  exit(1)
}
