#!/usr/bin/env swift
//
//  main.swift
//  fan-curve-dev
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-12-27.
//  Copyright © 2026, all rights reserved.
//

import Foundation

struct Failure: Error, CustomStringConvertible {
  let description: String

  init(_ description: String) {
    self.description = description
  }
}

// MARK: - Output

enum Output {
  static func info(_ message: String) {
    FileHandle.standardError.write(Data("fan-curve-dev: \(message)\n".utf8))
  }
}

let files = FileManager.default
let environment = ProcessInfo.processInfo.environment

func required(_ name: String) throws -> String {
  guard let value = environment[name], !value.trimmingCharacters(in: .whitespaces).isEmpty else {
    throw Failure("Set \(name) in the Makefile and retry the Make target.")
  }
  return value
}

func path(_ name: String) throws -> URL {
  URL(fileURLWithPath: try required(name)).standardizedFileURL
}

@discardableResult
func invoke(
  _ executable: String,
  _ arguments: [String],
  capture: Bool = false,
  settings: [String: String] = [:]
) throws -> String {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = [executable] + arguments
  process.environment = environment.merging(settings) { _, new in new }
  let output = capture ? Pipe() : nil
  if let output { process.standardOutput = output }
  Output.info("command=\(executable) state=started")
  try process.run()
  let data = output?.fileHandleForReading.readDataToEndOfFile() ?? Data()
  process.waitUntilExit()
  let text = String(data: data, encoding: .utf8) ?? data.base64EncodedString()
  guard process.terminationStatus == 0 else {
    throw Failure("\(executable) exited \(process.terminationStatus).\n\(text)")
  }
  Output.info("command=\(executable) state=finished")
  return text.trimmingCharacters(in: .whitespacesAndNewlines)
}

func replace(_ destination: URL, with source: URL) throws {
  guard destination != source else { return }
  Output.info("copy=\(source.lastPathComponent) destination=\(destination.path)")
  if files.fileExists(atPath: destination.path) {
    try files.removeItem(at: destination)
  }
  try files.createDirectory(
    at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
  try files.copyItem(at: source, to: destination)
}

func toolchain(_ action: String, scheme: String, configuration: String) throws {
  let directory = scheme == "FanCurveUITests" ? "UI_TEST_DERIVED_DATA_PATH" : "BUILD_DIR"
  var arguments = [
    "toolchain", action, "--generator", try required("SWIFT_XCODE_GENERATOR"),
    "--workspace", try required("SWIFT_XCODE_WORKSPACE"),
    "--scheme", scheme, "--configuration", configuration, "--derived-data-path",
    try required(directory),
  ]
  for name in try required("APP_SETTINGS").split(separator: " ").map(String.init) {
    if name == "RELEASE_TAG", action == "test" {
      arguments.append("RELEASE_TAG=test-release-tag")
    } else {
      arguments.append("\(name)=\(environment[name] ?? "")")
    }
  }
  try invoke(required("SWIFT_MK_BIN"), arguments)
}

func compile(_ options: [String]) throws {
  if options.first == "--scheme", let scheme = options.last,
    ["FanCurveUITests", "FanCurveTestControl"].contains(scheme)
  {
    try toolchain("build", scheme: scheme, configuration: "Debug")
    return
  }
  guard options.isEmpty || options == ["--debug"] || options == ["--release-assets"] else {
    throw Failure("Run make build, make run or make release-build.")
  }
  let configuration = try required("CONFIGURATION")
  guard options != ["--debug"] || configuration == "Debug" else {
    throw Failure("make run requires Debug.")
  }
  guard options != ["--release-assets"] || configuration == "Release" else {
    throw Failure("make release-build requires Release.")
  }
  try invoke("Scripts/GenerateIcons/main.swift", [])
  try toolchain("build", scheme: required("APP_NAME"), configuration: configuration)
  if options == ["--debug"] { return }
  try replace(path("APP_DEST"), with: path("APP_SOURCE"))
  if options == ["--release-assets"] {
    try makeDiskImage()
    try stageRelease()
    let asset = try path("RELEASE_DMG_PATH")
    try replace(
      URL(fileURLWithPath: "dist").appendingPathComponent(asset.lastPathComponent), with: asset)
  }
}

func makeDiskImage() throws {
  let app = try path("APP_DEST")
  let staging = try path("BUILD_DIR").appendingPathComponent("dmg")
  let diskImage = try path("DMG_PATH")
  Output.info("staging=\(staging.path)")
  if files.fileExists(atPath: staging.path) { try files.removeItem(at: staging) }
  try replace(staging.appendingPathComponent(app.lastPathComponent), with: app)
  try files.createSymbolicLink(
    atPath: staging.appendingPathComponent("Applications").path,
    withDestinationPath: "/Applications")
  let bundles = try files.contentsOfDirectory(atPath: staging.path).filter { $0.hasSuffix(".app") }
  guard bundles == [app.lastPathComponent] else {
    throw Failure("Expected one app in \(staging.path). Found \(bundles).")
  }
  try invoke(
    "hdiutil",
    [
      "create", "-volname", try required("DMG_VOLUME_NAME"), "-srcfolder", staging.path,
      "-fs", "HFS+", "-format", "UDZO", "-ov", diskImage.path,
    ])
  if let identity = environment["DMG_SIGN_IDENTITY"], !identity.isEmpty {
    try invoke(
      required("SWIFT_MK_BIN"),
      ["codesign-run", "--mode", "dmg", diskImage.path],
      settings: ["SWIFT_MK_SIGN_IDENTITY": identity])
  }
}

func stageRelease() throws {
  try replace(path("RELEASE_DMG_PATH"), with: path("DMG_PATH"))
}

func generateAppcast() throws {
  let updates = try path("SPARKLE_UPDATES_DIR")
  let repository = try required("GH_REPOSITORY")
  let mapping = updates.appendingPathComponent("asset-tags.tsv")
  let key = try path("SPARKLE_PRIVATE_KEY_FILE")
  guard files.isReadableFile(atPath: key.path) else {
    throw Failure("SPARKLE_PRIVATE_KEY_FILE must point to a readable private key.")
  }
  guard files.isReadableFile(atPath: mapping.path) else {
    throw Failure("Missing asset mapping at \(mapping.path).")
  }
  let generator = try invoke(
    "Scripts/FindSparkleTool/main.swift",
    [required("BUILD_DIR"), "generate_appcast"],
    capture: true)
  try invoke(
    generator,
    [
      "--ed-key-file", key.path, "--download-url-prefix",
      "https://github.com/\(repository)/releases/download/__RELEASE_TAG__/",
      "--maximum-versions", "0", "--maximum-deltas", "0", updates.path,
    ])
  try invoke(
    "Scripts/RewriteAppcastURLs/main.swift",
    [
      "--appcast", updates.appendingPathComponent("appcast.xml").path, "--mapping", mapping.path,
      "--repository", repository,
    ])
}

func prepareUpdates(from asset: URL) throws {
  let updates = try path("SPARKLE_UPDATES_DIR")
  let tag = try required("RELEASE_TAG")
  guard files.isReadableFile(atPath: asset.path) else {
    throw Failure("Missing disk image at \(asset.path).")
  }
  Output.info("preparing=\(asset.lastPathComponent)")
  if files.fileExists(atPath: updates.path) { try files.removeItem(at: updates) }
  try replace(updates.appendingPathComponent(asset.lastPathComponent), with: asset)
  try "\(tag)\t\(asset.lastPathComponent)\n".write(
    to: updates.appendingPathComponent("asset-tags.tsv"), atomically: true, encoding: .utf8)
  try generateAppcast()
}

func downloadUpdate() throws {
  let folder = try path("BUILD_DIR").appendingPathComponent("appcast-download")
  Output.info("downloading=\(folder.path)")
  if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
  try invoke(
    "gh",
    [
      "release", "download", try required("RELEASE_TAG"), "--repo", try required("GH_REPOSITORY"),
      "--pattern", "FanCurve-*.dmg", "--dir", folder.path,
    ])
  let assets = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
  guard assets.count == 1, let asset = assets.first else {
    throw Failure("Expected one Fan Curve disk image. Found \(assets.count).")
  }
  try prepareUpdates(from: asset)
}

do {
  let arguments = CommandLine.arguments.dropFirst()
  switch arguments.first {
  case "compile": try compile(Array(arguments.dropFirst()))
  case "test":
    guard let scheme = arguments.dropFirst().first else { throw Failure("Run make test.") }
    try toolchain("test", scheme: scheme, configuration: "Debug")
    // Tuist test drops schemes outside the test plan. Quality checks need the full workspace.
    let generator = try required("SWIFT_XCODE_GENERATOR")
    try invoke(required("SWIFT_MK_BIN"), ["toolchain", "generate", "--generator", generator])
  case "dmg": try makeDiskImage()
  case "release-assets": try stageRelease()
  case "prepare-sparkle-updates": try prepareUpdates(from: path("RELEASE_DMG_PATH"))
  case "generate-sparkle-appcast": try generateAppcast()
  case "appcast": try downloadUpdate()
  default: throw Failure("Run make build to lint and compile Fan Curve.")
  }
} catch {
  Output.info("state=failed reason=\(error)")
  exit(1)
}
