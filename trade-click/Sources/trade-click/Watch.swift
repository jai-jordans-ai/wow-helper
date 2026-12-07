import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

/// One look at the WoW window. Points are global display coordinates (top-left origin).
struct Scene {
    var tradeOpen: Bool
    /// Bottom section of the trade window: the left "Will not be traded" slot.
    var bottom: CGPoint?
    /// The other player's "Will not be traded" slot. Present even while it is empty.
    var theirSlot: CGPoint?
    /// That same slot, only once a lockbox has filled it.
    var lockbox: CGPoint?
    /// "Pick Lock" on their item. The text turns green after a successful right-click.
    var pickLock: Bool
    var lockboxScore: Double?
    var tradeButton: CGPoint?
    /// Accept on the "Are you sure you want to accept this trade?" dialog.
    var confirmAccept: CGPoint?
    /// Human-readable OCR / slot notes for calibrate and --verbose.
    var detail: String
}

enum WatchError: Error, CustomStringConvertible {
    case permission
    case failed(String)

    var description: String {
        switch self {
        case .permission:
            return "Screen Recording permission is required. System Settings > Privacy & Security > Screen & System Audio Recording: enable the app you launch trade-click from, then relaunch it."
        case let .failed(message):
            return message
        }
    }
}

/// Captures the WoW window and finds the trade slots by the "Will not be traded" label.
enum Watch {
    static let wowBundlePrefix = "com.blizzard.worldofwarcraft"
    /// Mean color spread plus brightness variation. Empty slots sit below this; item icons sit above.
    static let filledScore = 26.0

    static func matchApps(_ apps: [SCRunningApplication], name: String?) -> [SCRunningApplication] {
        let candidates = apps.filter { !$0.bundleIdentifier.lowercased().hasPrefix("com.apple.") }
        if let name {
            let needle = name.lowercased()
            return candidates.filter {
                $0.applicationName.lowercased().contains(needle)
                    || $0.bundleIdentifier.lowercased().contains(needle)
            }
        }
        let byBundle = candidates.filter { $0.bundleIdentifier.lowercased().hasPrefix(wowBundlePrefix) }
        if !byBundle.isEmpty { return byBundle }
        return candidates.filter {
            let n = $0.applicationName.lowercased()
            return n.contains("wow") || n.contains("warcraft")
        }
    }

    static func look(appName: String?) async throws -> Scene? {
        let content = try await shareableContent()
        let matches = matchApps(content.applications, name: appName)
        let windows = content.windows.filter { window in
            guard window.isOnScreen, window.frame.width >= 200, window.frame.height >= 200,
                  let owner = window.owningApplication else { return false }
            return matches.contains { $0.processID == owner.processID }
        }
        guard let window = windows.max(by: {
            $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        }) else { return nil }

        let image = try await capture(window)
        let bounds = clickBounds(for: window)
        return read(image: image, bounds: bounds)
    }

    // MARK: Capture

    private static func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw map(error)
        }
    }

    private static func capture(_ window: SCWindow) async throws -> CGImage {
        let scale = NSScreen.screens.max(by: { $0.backingScaleFactor < $1.backingScaleFactor })?.backingScaleFactor ?? 2
        var pixelW = max(2, Int(window.frame.width * scale))
        var pixelH = max(2, Int(window.frame.height * scale))
        let cap = 1600
        if pixelW > cap {
            let ratio = Double(cap) / Double(pixelW)
            pixelW = cap
            pixelH = max(2, Int(Double(pixelH) * ratio))
        }
        let config = SCStreamConfiguration()
        config.width = pixelW
        config.height = pixelH
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = false
        let filter = SCContentFilter(desktopIndependentWindow: window)
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw map(error)
        }
    }

    private static func map(_ error: Error) -> Error {
        let ns = error as NSError
        if ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.userDeclined.rawValue {
            return WatchError.permission
        }
        return WatchError.failed(error.localizedDescription)
    }

    /// CGWindow bounds are top-left origin, which is the space mouse clicks use.
    /// Fall back to the ScreenCaptureKit frame, which uses that same space.
    private static func clickBounds(for window: SCWindow) -> CGRect {
        if let bounds = cgWindowBounds(window.windowID), bounds.width > 1, bounds.height > 1 {
            return bounds
        }
        return window.frame
    }

    private static func cgWindowBounds(_ id: CGWindowID) -> CGRect? {
        guard let infos = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let info = infos.first else { return nil }
        let raw = info[kCGWindowBounds as String]
        let dict: [String: Any]?
        if let d = raw as? [String: Any] {
            dict = d
        } else if let d = raw as? NSDictionary {
            dict = d as? [String: Any]
        } else {
            dict = nil
        }
        guard let dict,
              let x = number(dict["X"]),
              let y = number(dict["Y"]),
              let w = number(dict["Width"]),
              let h = number(dict["Height"]) else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let n as NSNumber: return n.doubleValue
        case let d as Double: return d
        case let i as Int: return Double(i)
        default: return nil
        }
    }

    // MARK: Read the trade window

    private static func read(image: CGImage, bounds: CGRect) -> Scene {
        let size = CGSize(width: image.width, height: image.height)
        let raw = recognize(image)
        let hits = merge(raw)
        // Raw hits, so the two "Will not be traded" captions stay on their own sides.
        let labels = dedupe(raw.filter { isNotTraded($0.text) })
        let cancels = hits.filter { normalize($0.text) == "cancel" }
        let trades = hits.filter { normalize($0.text) == "trade" }
        // Pair Trade with the Cancel on its own row. The confirm dialog has a second Cancel.
        let trade = trades.min { a, b in
            cancelDistance(a, cancels: cancels) < cancelDistance(b, cancels: cancels)
        }
        // Use the unmerged word so "Accept" is not glued to the Cancel beside it.
        let confirm = confirmButton(raw: raw, merged: hits)

        let bottomPixel = bottomPoint(labels: labels, image: image, imageSize: size)
        let slots = tradeSlots(labels: labels, image: image, size: size)
        let pickLock = sawPickLock(raw: raw, merged: hits, labels: labels, image: image, trade: trade)

        var notes: [String] = []
        if labels.isEmpty {
            notes.append("no \"Will not be traded\" label")
        } else {
            notes.append("\(labels.count) \"Will not be traded\" label\(labels.count == 1 ? "" : "s")")
        }
        if let slots {
            notes.append(String(format: "their score %.0f mine %.0f", slots.theirScore, slots.myScore))
            if let right = labels.max(by: { $0.center.x < $1.center.x }) {
                notes.append(String(format: "aim %.0fpx left of their caption", right.box.minX - slots.theirs.x))
            }
        }
        if pickLock { notes.append("pick lock") }
        if trade == nil { notes.append("Trade button not seen") }
        if confirm != nil { notes.append("confirm Accept visible") }

        func screen(_ pixel: CGPoint) -> CGPoint {
            CGPoint(
                x: bounds.minX + (pixel.x / size.width) * bounds.width,
                y: bounds.minY + (pixel.y / size.height) * bounds.height
            )
        }

        return Scene(
            tradeOpen: !labels.isEmpty || (trade != nil && !cancels.isEmpty),
            bottom: bottomPixel.map(screen),
            theirSlot: slots.map { screen($0.theirs) },
            lockbox: slots?.filled.map(screen),
            pickLock: pickLock,
            lockboxScore: slots?.theirScore,
            tradeButton: trade.map { screen($0.center) },
            confirmAccept: confirm.map { screen($0.center) },
            detail: notes.joined(separator: "; ")
        )
    }

    /// Accept under "Are you sure you want to accept this trade?", not the warning text.
    private static func confirmButton(raw: [Hit], merged: [Hit]) -> Hit? {
        let prompts = merged.filter { isConfirmPrompt($0.text) }
        guard let prompt = prompts.max(by: { promptScore($0.text) < promptScore($1.text) }) else { return nil }
        let accepts = raw.filter { normalize($0.text) == "accept" }
        let nearby = accepts.filter { hit in
            hit.center.y + 8 >= prompt.box.minY && distance(hit.center, prompt.center) < 360
        }
        return nearby.min { distance($0.center, prompt.center) < distance($1.center, prompt.center) }
    }

    private static func isConfirmPrompt(_ text: String) -> Bool {
        let n = normalize(text)
        if n.contains("accept this trade") { return true }
        if n.contains("are you sure") { return true }
        return n.contains("sure") && n.contains("accept")
    }

    private static func promptScore(_ text: String) -> Int {
        let n = normalize(text)
        if n.contains("accept this trade") { return 3 }
        if n.contains("are you sure") { return 2 }
        return 1
    }

    private static func cancelDistance(_ hit: Hit, cancels: [Hit]) -> CGFloat {
        let sameRow = cancels.filter { abs($0.center.y - hit.center.y) < max(hit.box.height, 20) * 2.5 }
        let pool = sameRow.isEmpty ? cancels : sameRow
        return pool.map { distance($0.center, hit.center) }.min() ?? .greatestFiniteMagnitude
    }

    private struct Hit {
        var text: String
        var box: CGRect
        var center: CGPoint { CGPoint(x: box.midX, y: box.midY) }
    }

    private static func recognize(_ image: CGImage) -> [Hit] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.customWords = ["Trade", "Cancel", "Accept", "Will", "traded", "sure", "Pick", "Lock"]
        request.minimumTextHeight = 0.004
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            Log.warn("Could not read the screen: \(error.localizedDescription)")
            return []
        }
        let size = CGSize(width: image.width, height: image.height)
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return Hit(text: text, box: pixelBox(observation.boundingBox, size: size))
        }
    }

    /// Vision boxes are normalized with the origin at the bottom-left. Image pixels are top-left.
    private static func pixelBox(_ box: CGRect, size: CGSize) -> CGRect {
        CGRect(
            x: box.minX * size.width,
            y: (1 - box.maxY) * size.height,
            width: box.width * size.width,
            height: box.height * size.height
        )
    }

    /// Glue split words ("Will" "not" "be" "traded") without joining the left and right slots.
    private static func merge(_ hits: [Hit]) -> [Hit] {
        let sorted = hits.sorted {
            if abs($0.center.y - $1.center.y) > 10 { return $0.center.y < $1.center.y }
            return $0.box.minX < $1.box.minX
        }
        var lines: [Hit] = []
        for hit in sorted {
            if let last = lines.indices.last {
                let line = lines[last]
                let gap = max(20, max(line.box.height, hit.box.height) * 1.4)
                let sameRow = abs(line.center.y - hit.center.y) <= max(line.box.height, hit.box.height, 8)
                if sameRow && hit.box.minX <= line.box.maxX + gap {
                    lines[last].text = line.text + " " + hit.text
                    lines[last].box = line.box.union(hit.box)
                    continue
                }
            }
            lines.append(hit)
        }
        return lines
    }

    private static func dedupe(_ labels: [Hit]) -> [Hit] {
        var kept: [Hit] = []
        for label in labels.sorted(by: { $0.center.x < $1.center.x }) {
            if let last = kept.last,
               abs(last.center.x - label.center.x) < 36,
               abs(last.center.y - label.center.y) < 36 {
                continue
            }
            kept.append(label)
        }
        return kept
    }

    private static func isNotTraded(_ text: String) -> Bool {
        let n = normalize(text)
        guard n.count <= 32 else { return false }
        return n.contains("not") && n.contains("trad")
    }

    private static func normalize(_ text: String) -> String {
        String(text.lowercased().map { $0.isLetter ? $0 : " " })
            .split(separator: " ")
            .joined(separator: " ")
    }

    /// Left-hand bottom slot, the icon sitting beside that caption.
    private static func bottomPoint(labels: [Hit], image: CGImage, imageSize: CGSize) -> CGPoint? {
        guard let label = labels.min(by: { $0.center.x < $1.center.x }) else { return nil }
        let background = panelBackground(image: image, labels: labels, size: imageSize)
        return slotSquare(beside: label, image: image, size: imageSize, background: background).map(aimPoint)
    }

    private struct SlotWatch {
        var theirs: CGPoint
        var filled: CGPoint?
        var theirScore: Double
        var myScore: Double
    }

    /// My slot is the left "Will not be traded". Theirs is the right one.
    /// Each icon is measured from the capture, just left of its own caption.
    /// A lockbox counts when their square is clearly fuller, or greener, than mine.
    private static func tradeSlots(labels: [Hit], image: CGImage, size: CGSize) -> SlotWatch? {
        guard labels.count >= 2,
              let mine = labels.min(by: { $0.center.x < $1.center.x }),
              let theirs = labels.max(by: { $0.center.x < $1.center.x }),
              theirs.center.x > mine.center.x + 24 else { return nil }
        let background = panelBackground(image: image, labels: labels, size: size)
        guard let theirRect = slotSquare(beside: theirs, image: image, size: size, background: background),
              let myRect = slotSquare(beside: mine, image: image, size: size, background: background) else { return nil }
        guard let theirScore = occupancy(image, theirRect),
              let myScore = occupancy(image, myRect) else { return nil }
        // The measured square's midpoint still sits a little left of the icon.
        let theirPoint = aimPoint(theirRect)
        let theirGreen = greenRatio(image, theirRect)
        let myGreen = greenRatio(image, myRect)
        let filledByScore = theirScore >= myScore + 12 && theirScore >= 28
        let filledByColor = theirGreen >= myGreen + 0.08 && theirGreen >= 0.12
        let filled = (filledByScore || filledByColor) ? theirPoint : nil
        return SlotWatch(theirs: theirPoint, filled: filled, theirScore: theirScore, myScore: myScore)
    }

    private struct RGB { var r, g, b: Double }

    /// Grey-brown panel beside the captions, so the slot square stands out against it.
    private static func panelBackground(image: CGImage, labels: [Hit], size: CGSize) -> RGB {
        var patches: [RGB] = []
        for label in labels {
            let above = CGRect(
                x: label.box.midX - 4,
                y: label.box.minY - label.box.height * 2.4,
                width: 8,
                height: max(6, label.box.height * 0.7)
            )
            let right = CGRect(x: label.box.maxX + 3, y: label.box.midY - 3, width: 8, height: 6)
            for rect in [above, right] {
                guard let color = averageColor(image, rect, size: size) else { continue }
                let chroma = max(color.r, color.g, color.b) - min(color.r, color.g, color.b)
                let luma = (color.r + color.g + color.b) / 3
                if chroma < 48 && luma > 35 && luma < 150 { patches.append(color) }
            }
        }
        if !patches.isEmpty {
            let n = Double(patches.count)
            return RGB(
                r: patches.reduce(0) { $0 + $1.r } / n,
                g: patches.reduce(0) { $0 + $1.g } / n,
                b: patches.reduce(0) { $0 + $1.b } / n
            )
        }
        return RGB(r: 74, g: 66, b: 54)
    }

    /// The slot is the tall square immediately left of this caption. A fixed offset
    /// was landing left of that square, because the offset was wider than the icon.
    private static func slotSquare(beside label: Hit, image: CGImage, size: CGSize, background: RGB) -> CGRect? {
        let textH = max(label.box.height, 8)
        let span = max(textH * 2.7, 32)
        // Cover the icon left of the words, plus the left part of the caption box in case
        // the text box itself swallowed the icon.
        let search = CGRect(
            x: label.box.minX - span,
            y: label.box.midY - span * 0.9,
            width: span + min(label.box.width * 0.55, span),
            height: span * 1.8
        )
        guard let grid = readGrid(image, search, size: size) else {
            return geometricSlot(beside: label, size: size)
        }

        let tallNeed = max(8, Int(textH * 1.3))
        var iconCol = [Bool](repeating: false, count: grid.width)
        for x in 0..<grid.width {
            var run = 0
            var best = 0
            for y in 0..<grid.height {
                if grid.differs(x, y, from: background) {
                    run += 1
                    if run > best { best = run }
                } else {
                    run = 0
                }
            }
            iconCol[x] = best >= tallNeed
        }

        // The caption's own icon is the rightmost tall run. A slot further left is the other player.
        var x = grid.width - 1
        while x >= 0 && !iconCol[x] { x -= 1 }
        guard x >= 0 else { return geometricSlot(beside: label, size: size) }
        let right = x
        while x >= 0 && iconCol[x] { x -= 1 }
        let left = x + 1

        var top = grid.height
        var bottom = -1
        let colWidth = right - left + 1
        let rowNeed = max(3, colWidth / 6)
        for y in 0..<grid.height {
            var count = 0
            for xx in left...right where grid.differs(xx, y, from: background) { count += 1 }
            if count >= rowNeed {
                if y < top { top = y }
                if y > bottom { bottom = y }
            }
        }
        guard bottom > top + 6 else { return geometricSlot(beside: label, size: size) }

        var width = colWidth
        let height = bottom - top + 1
        // The frame border can make a wide blob. Keep the square that touches the caption.
        if width > Int(Double(height) * 1.35) {
            width = height
        }
        let useLeft = right - width + 1
        let rect = CGRect(
            x: search.minX + CGFloat(useLeft),
            y: search.minY + CGFloat(top),
            width: CGFloat(width),
            height: CGFloat(height)
        )
        guard rect.width >= 10, rect.height >= 10 else { return geometricSlot(beside: label, size: size) }
        guard rect.maxX >= label.box.minX - span * 0.45 else { return geometricSlot(beside: label, size: size) }
        return rect
    }

    /// Used when the square cannot be seen. Sits just left of the words, on the icon,
    /// rather than a full extra icon-width further left.
    private static func geometricSlot(beside label: Hit, size: CGSize) -> CGRect? {
        let textH = max(label.box.height, 8)
        let side = max(textH * 2.2, 26)
        let centerX = label.box.minX - max(textH * 0.55, 6)
        let centerY = label.box.midY + textH * 0.35
        let rect = CGRect(x: centerX - side / 2, y: centerY - side / 2, width: side, height: side)
        let hit = rect.intersection(CGRect(origin: .zero, size: size))
        guard hit.width >= 10, hit.height >= 10 else { return nil }
        return hit
    }

    /// The measured square's center sits a little above the icon and a little left of it.
    /// Aim in the middle of the icon.
    private static func aimPoint(_ rect: CGRect) -> CGPoint {
        CGPoint(
            x: rect.midX + max(10, rect.width * 0.3),
            y: rect.midY + max(10, rect.height * 0.2) + 12
        )
    }

    private struct PixelGrid {
        var width: Int
        var height: Int
        var data: [UInt8]

        func differs(_ x: Int, _ y: Int, from background: RGB) -> Bool {
            guard x >= 0, y >= 0, x < width, y < height else { return false }
            let i = (y * width + x) * 4
            if data[i + 3] < 16 { return false }
            let dr = Double(data[i]) - background.r
            let dg = Double(data[i + 1]) - background.g
            let db = Double(data[i + 2]) - background.b
            return (dr * dr + dg * dg + db * db).squareRoot() > 34
        }
    }

    private static func readGrid(_ image: CGImage, _ rect: CGRect, size: CGSize) -> PixelGrid? {
        let bounds = CGRect(origin: .zero, size: size)
        let rect = rect.integral.intersection(bounds)
        guard rect.width >= 8, rect.height >= 8 else { return nil }
        let cropRect = CGRect(
            x: rect.minX,
            y: CGFloat(image.height) - rect.maxY,
            width: rect.width,
            height: rect.height
        )
        guard let crop = image.cropping(to: cropRect) else { return nil }
        let w = crop.width
        let h = crop.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        return PixelGrid(width: w, height: h, data: data)
    }

    private static func averageColor(_ image: CGImage, _ rect: CGRect, size: CGSize) -> RGB? {
        guard let grid = readGrid(image, rect, size: size) else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        for i in stride(from: 0, to: grid.data.count, by: 4) {
            if grid.data[i + 3] < 16 { continue }
            r += Double(grid.data[i])
            g += Double(grid.data[i + 1])
            b += Double(grid.data[i + 2])
            n += 1
        }
        guard n > 4 else { return nil }
        return RGB(r: r / n, g: g / n, b: b / n)
    }

    /// Green "Pick Lock" replaces their "Will not be traded" after a right-click.
    /// A manual right-click counts: the words, or green text on that same caption row.
    private static func sawPickLock(raw: [Hit], merged: [Hit], labels: [Hit], image: CGImage, trade: Hit?) -> Bool {
        let hits = raw + merged
        if hits.contains(where: { isPickLockText($0.text) && inTradeCluster($0, labels: labels, trade: trade) }) {
            return true
        }
        guard let left = labels.min(by: { $0.center.x < $1.center.x }) else { return false }
        let rightCaptionRemains = labels.contains { $0.center.x > left.center.x + 48 }
        guard !rightCaptionRemains else { return false }
        let row = max(26, left.box.height * 2.2)
        return hits.contains { hit in
            hit.center.x > left.center.x + 40
                && abs(hit.center.y - left.center.y) < row
                && !isNotTraded(hit.text)
                && !isChrome(hit.text)
                && (isPickLockText(hit.text) || greenRatio(image, hit.box.insetBy(dx: -3, dy: -2)) >= 0.04)
        }
    }

    private static func isPickLockText(_ text: String) -> Bool {
        let n = normalize(text)
        if n == "pick lock" || n == "picklock" || n == "lock pick" || n == "picked lock" || n == "lock picked" {
            return true
        }
        if n.contains("pick lock") || n.contains("picked lock") { return true }
        // The spell name on that caption row. "lockpicking 300" from an addon is not this short.
        return n == "lockpicking" || n == "lock picking"
    }

    private static func isChrome(_ text: String) -> Bool {
        let n = normalize(text)
        return n == "trade" || n == "cancel" || n == "accept" || n.isEmpty
    }

    /// Keep "Pick Lock" on the trade window. The lockpicking addon elsewhere must not count.
    private static func inTradeCluster(_ hit: Hit, labels: [Hit], trade: Hit?) -> Bool {
        if let left = labels.min(by: { $0.center.x < $1.center.x }) {
            let row = abs(hit.center.y - left.center.y) < max(80, left.box.height * 6)
            let beside = hit.center.x > left.center.x + 24 && hit.center.x < left.center.x + 460
            if row && beside { return true }
        }
        if let trade {
            let aboveButton = hit.center.y <= trade.center.y + 20 && trade.center.y - hit.center.y < 360
            let sameColumn = abs(hit.center.x - trade.center.x) < 260
            if aboveButton && sameColumn { return true }
        }
        return false
    }

    private static func greenRatio(_ image: CGImage, _ rect: CGRect) -> Double {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = rect.integral.intersection(bounds)
        guard rect.width >= 4, rect.height >= 4 else { return 0 }
        let cropRect = CGRect(x: rect.minX, y: CGFloat(image.height) - rect.maxY, width: rect.width, height: rect.height)
        guard let crop = image.cropping(to: cropRect) else { return 0 }
        let w = crop.width
        let h = crop.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        var green = 0
        var seen = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            if data[i + 3] < 16 { continue }
            seen += 1
            let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
            if g > r + 18 && g > b + 18 && g > 60 { green += 1 }
        }
        guard seen > 8 else { return 0 }
        return Double(green) / Double(seen)
    }

    private static func occupancy(_ image: CGImage, _ rect: CGRect) -> Double? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = rect.integral.intersection(bounds)
        guard rect.width >= 6, rect.height >= 6 else { return nil }
        // CGImage crops from the lower-left. `rect` is measured from the top-left.
        let cropRect = CGRect(
            x: rect.minX,
            y: CGFloat(image.height) - rect.maxY,
            width: rect.width,
            height: rect.height
        )
        guard let crop = image.cropping(to: cropRect) else { return nil }
        let w = crop.width
        let h = crop.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &data,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))

        var chroma = 0.0
        var luma = 0.0
        var count = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            if data[i + 3] < 16 { continue }
            let c0 = Double(data[i])
            let c1 = Double(data[i + 1])
            let c2 = Double(data[i + 2])
            chroma += max(c0, c1, c2) - min(c0, c1, c2)
            luma += (c0 + c1 + c2) / 3
            count += 1
        }
        guard count > 8 else { return nil }
        let n = Double(count)
        let meanLuma = luma / n
        var variance = 0.0
        var seen = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            if data[i + 3] < 16 { continue }
            let value = (Double(data[i]) + Double(data[i + 1]) + Double(data[i + 2])) / 3
            variance += (value - meanLuma) * (value - meanLuma)
            seen += 1
        }
        let spread = (variance / Double(seen)).squareRoot()
        return chroma / n + spread
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
