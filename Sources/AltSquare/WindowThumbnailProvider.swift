import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Captures and caches live window preview thumbnails off the main thread using `ScreenCaptureKit`.
actor WindowThumbnailProvider {
    private var cache: [UInt32: CGImage] = [:]
    private var cacheOrder: [UInt32] = []
    private var sessionWindowsByID: [UInt32: SCWindow] = [:]

    private let maxCacheEntries = 36

    /// Returns the most recently cached thumbnail for `windowID`, if available (instant, no capture).
    func cachedImage(for windowID: UInt32) -> CGImage? {
        cache[windowID]
    }

    /// Batch lookup of cached thumbnails for instant frame-1 rendering of horizontal grids.
    func cachedImages(for windowIDs: [UInt32]) -> [UInt32: CGImage] {
        var result: [UInt32: CGImage] = [:]
        for id in windowIDs {
            if let image = cache[id] {
                result[id] = image
            }
        }
        return result
    }

    /// Refreshes the `SCShareableContent` window snapshot for a new switcher HUD session.
    func beginSession() async {
        guard Permissions.isScreenRecordingGranted else {
            sessionWindowsByID = [:]
            return
        }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                true,
                onScreenWindowsOnly: false
            )
            var map: [UInt32: SCWindow] = [:]
            for window in content.windows {
                map[window.windowID] = window
            }
            sessionWindowsByID = map
        } catch {
            sessionWindowsByID = [:]
        }
    }

    func endSession() {
        sessionWindowsByID = [:]
    }

    /// Captures a fresh preview image for `windowID` (falling back to cached image if capture fails).
    func captureThumbnail(for windowID: UInt32, maxDimension: CGFloat = 720) async -> CGImage? {
        guard Permissions.isScreenRecordingGranted else {
            return nil
        }

        if sessionWindowsByID.isEmpty {
            await beginSession()
        }

        guard let scWindow = sessionWindowsByID[windowID] else {
            return cache[windowID]
        }

        let frame = scWindow.frame
        guard frame.width >= 40, frame.height >= 40 else {
            return cache[windowID]
        }

        let scale = min(1.0, maxDimension / max(frame.width, frame.height))
        let config = SCStreamConfiguration()
        config.width = max(1, Int((frame.width * scale).rounded()))
        config.height = max(1, Int((frame.height * scale).rounded()))
        config.showsCursor = false
        config.scalesToFit = true
        config.ignoreShadowsSingleWindow = true

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)

        do {
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
            storeInCache(image, for: windowID)
            return image
        } catch {
            return cache[windowID]
        }
    }

    private func storeInCache(_ image: CGImage, for windowID: UInt32) {
        cache[windowID] = image
        cacheOrder.removeAll { $0 == windowID }
        cacheOrder.append(windowID)

        while cacheOrder.count > maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }
}
