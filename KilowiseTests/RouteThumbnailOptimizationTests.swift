import os
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Kilowise

@MainActor
final class RouteThumbnailOptimizationTests: XCTestCase {
    private var tempDirectory: URL!
    private var container: ModelContainer!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kilowise-thumb-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        container = try TestSupport.container()
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        container = nil
    }

    private func solidImage(_ color: UIColor = .systemBlue) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 12, height: 10), format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 10))
        }
    }

    // MARK: - RouteSnapshotCache (Memory + Disk L2 + LRU + Cleanup)

    func testCompletedThumbnailSurvivesMemoryEvictionViaDiskCache() async {
        let cache = RouteSnapshotCache(directory: tempDirectory, memoryCountLimit: 10, diskFileLimit: 10)
        let serverID = UUID()
        let recordKey = DriveRecord.key(serverID: serverID, carID: 1, id: 42)
        let key = RouteSnapshotCache.cacheKey(recordKey: recordKey, size: CGSize(width: 74, height: 58), isDark: false)

        await cache.storeAndPersist(solidImage(.systemTeal), forKey: key)
        XCTAssertNotNil(cache.memoryImage(forKey: key), "Freshly stored image is available synchronously")

        // Simulate a cold launch where the in-memory NSCache is empty.
        cache.clearMemory()
        XCTAssertNil(cache.memoryImage(forKey: key))

        let restored = await cache.cachedImage(forKey: key, persistable: true)
        XCTAssertNotNil(restored, "Completed drive thumbnail is restored from disk")
        XCTAssertNotNil(cache.memoryImage(forKey: key), "Disk hit repopulates the memory cache")
    }

    func testInProgressThumbnailIsNotPersistedToDisk() async {
        let cache = RouteSnapshotCache(directory: tempDirectory, memoryCountLimit: 10, diskFileLimit: 10)
        let key = RouteSnapshotCache.cacheKey(
            recordKey: DriveRecord.key(serverID: UUID(), carID: 1, id: 7),
            size: CGSize(width: 74, height: 58),
            isDark: true,
            routePointCount: 15
        )

        cache.store(solidImage(), forKey: key, persist: false)
        XCTAssertNotNil(cache.memoryImage(forKey: key))
        let count = await cache.diskFileCount()
        XCTAssertEqual(count, 0)

        cache.clearMemory()
        let restored = await cache.cachedImage(forKey: key, persistable: false)
        XCTAssertNil(restored)
    }

    func testCacheKeyOmitsRouteCountForCompletedDrivesAndSeparatesAppearance() {
        let recordKey = "server:1:drive:9"
        let size = CGSize(width: 74, height: 58)
        let light = RouteSnapshotCache.cacheKey(recordKey: recordKey, size: size, isDark: false)
        let dark = RouteSnapshotCache.cacheKey(recordKey: recordKey, size: size, isDark: true)
        let live = RouteSnapshotCache.cacheKey(recordKey: recordKey, size: size, isDark: false, routePointCount: 25)

        XCTAssertNotEqual(light, dark)
        XCTAssertFalse(light.contains(":p"), "Completed key must not depend on decoded route point count")
        XCTAssertTrue(live.hasSuffix(":p25"))
    }

    func testDiskCacheEvictsLeastRecentlyUsedEntries() async throws {
        let cache = RouteSnapshotCache(
            directory: tempDirectory,
            memoryCountLimit: 10,
            diskFileLimit: 2,
            diskTouchInterval: 0
        )
        let server = UUID()
        let keyA = RouteSnapshotCache.cacheKey(recordKey: DriveRecord.key(serverID: server, carID: 1, id: 1), size: CGSize(width: 74, height: 58), isDark: false)
        let keyB = RouteSnapshotCache.cacheKey(recordKey: DriveRecord.key(serverID: server, carID: 1, id: 2), size: CGSize(width: 74, height: 58), isDark: false)
        let keyC = RouteSnapshotCache.cacheKey(recordKey: DriveRecord.key(serverID: server, carID: 1, id: 3), size: CGSize(width: 74, height: 58), isDark: false)

        await cache.storeAndPersist(solidImage(.systemRed), forKey: keyA)
        try await Task.sleep(for: .milliseconds(30))
        await cache.storeAndPersist(solidImage(.systemGreen), forKey: keyB)
        try await Task.sleep(for: .milliseconds(30))

        // Touch A so B becomes the least recently used entry.
        cache.clearMemory()
        let hitA = await cache.cachedImage(forKey: keyA, persistable: true)
        XCTAssertNotNil(hitA)
        try await Task.sleep(for: .milliseconds(30))

        await cache.storeAndPersist(solidImage(.systemBlue), forKey: keyC)

        let count = await cache.diskFileCount()
        XCTAssertEqual(count, 2)

        cache.clearMemory()
        let restoredA = await cache.cachedImage(forKey: keyA, persistable: true)
        let restoredB = await cache.cachedImage(forKey: keyB, persistable: true)
        let restoredC = await cache.cachedImage(forKey: keyC, persistable: true)
        XCTAssertNotNil(restoredA, "Recently accessed entry stays")
        XCTAssertNil(restoredB, "Least recently used entry is evicted")
        XCTAssertNotNil(restoredC, "Newest entry stays")
    }

    func testRemovingOneServerDeletesOnlyThatServersDiskThumbnails() async {
        let cache = RouteSnapshotCache(directory: tempDirectory, memoryCountLimit: 10, diskFileLimit: 20)
        let serverA = UUID()
        let serverB = UUID()
        let keyA = RouteSnapshotCache.cacheKey(recordKey: DriveRecord.key(serverID: serverA, carID: 1, id: 1), size: CGSize(width: 74, height: 58), isDark: false)
        let keyB = RouteSnapshotCache.cacheKey(recordKey: DriveRecord.key(serverID: serverB, carID: 1, id: 1), size: CGSize(width: 74, height: 58), isDark: false)

        await cache.storeAndPersist(solidImage(.systemRed), forKey: keyA)
        await cache.storeAndPersist(solidImage(.systemBlue), forKey: keyB)

        await cache.removeAndWait(serverID: serverA)
        let afterRemoveA = await cache.diskFileCount()
        XCTAssertEqual(afterRemoveA, 1)

        let restoredA = await cache.cachedImage(forKey: keyA, persistable: true)
        let restoredB = await cache.cachedImage(forKey: keyB, persistable: true)
        XCTAssertNil(restoredA)
        XCTAssertNotNil(restoredB)

        await cache.removeAllAndWait()
        let afterRemoveAll = await cache.diskFileCount()
        XCTAssertEqual(afterRemoveAll, 0)
    }

    func testDiskStoreExcludesBackupWritesJPEGAndReadsLegacyPNG() async throws {
        let defaultDir = try XCTUnwrap(RouteThumbnailDiskStore.defaultDirectory)
        XCTAssertEqual(defaultDir.lastPathComponent, "RouteThumbnails")
        XCTAssertEqual(defaultDir.deletingLastPathComponent().lastPathComponent, "Application Support")

        let cache = RouteSnapshotCache(directory: tempDirectory, memoryCountLimit: 10, diskFileLimit: 20)
        let server = UUID()
        let legacyKey = RouteSnapshotCache.cacheKey(
            recordKey: DriveRecord.key(serverID: server, carID: 1, id: 101),
            size: CGSize(width: 74, height: 58),
            isDark: false
        )
        let freshKey = RouteSnapshotCache.cacheKey(
            recordKey: DriveRecord.key(serverID: server, carID: 1, id: 102),
            size: CGSize(width: 74, height: 58),
            isDark: true
        )

        let pngData = try XCTUnwrap(solidImage(.systemOrange).pngData())
        let legacyURL = tempDirectory.appendingPathComponent(
            RouteThumbnailDiskStore.filename(forKey: legacyKey, ext: "png")
        )
        try pngData.write(to: legacyURL, options: .atomic)

        let hasLegacy = await cache.hasCachedImage(forKey: legacyKey)
        XCTAssertTrue(hasLegacy)
        let restoredLegacy = await cache.cachedImage(forKey: legacyKey, persistable: true)
        XCTAssertNotNil(restoredLegacy, "Existing PNG thumbnails remain readable after format upgrade")

        await cache.storeAndPersist(solidImage(.systemPurple), forKey: freshKey)
        let jpegURL = tempDirectory.appendingPathComponent(
            RouteThumbnailDiskStore.filename(forKey: freshKey, ext: "jpg")
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: jpegURL.path), "New thumbnails persist as JPEG")

        let freshDirURL = URL(fileURLWithPath: tempDirectory.path)
        let values = try freshDirURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true, "Thumbnail directory is excluded from backups")
    }

    func testWarmMemoryLoadsDiskThumbnailsInParallel() async {
        let cache = RouteSnapshotCache(directory: tempDirectory, memoryCountLimit: 20, diskFileLimit: 20)
        let server = UUID()
        let keys = (1...4).map { id in
            RouteSnapshotCache.cacheKey(
                recordKey: DriveRecord.key(serverID: server, carID: 1, id: id),
                size: CGSize(width: 74, height: 58),
                isDark: false
            )
        }
        for key in keys {
            await cache.storeAndPersist(solidImage(.systemIndigo), forKey: key)
        }
        cache.clearMemory()
        for key in keys {
            XCTAssertNil(cache.memoryImage(forKey: key))
        }

        await cache.warmMemory(keys: keys)
        for key in keys {
            XCTAssertNotNil(cache.memoryImage(forKey: key), "warmMemory populates NSCache synchronously for frame 1")
        }
    }

    // MARK: - RouteSnapshotCoordinator (Concurrency, LIFO, Dedup, Cancellation)

    func testCoordinatorBoundsConcurrencyAndPrioritisesNewestRequestLIFO() async throws {
        let coordinator = RouteSnapshotCoordinator(maxConcurrent: 2)
        let gate = AsyncGate()
        let tracker = ConcurrencyTracker()
        let sample = solidImage()

        let taskA = Task {
            await coordinator.render(key: "a") {
                tracker.enter("a")
                await gate.wait()
                tracker.leave()
                return sample
            }
        }
        let taskB = Task {
            await coordinator.render(key: "b") {
                tracker.enter("b")
                await gate.wait()
                tracker.leave()
                return sample
            }
        }

        try await waitUntil { tracker.startedCount == 2 }

        // Enqueue c, d, e sequentially while both slots are occupied.
        let taskC = Task {
            await coordinator.render(key: "c") {
                tracker.enter("c")
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        let taskD = Task {
            await coordinator.render(key: "d") {
                tracker.enter("d")
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        let taskE = Task {
            await coordinator.render(key: "e") {
                tracker.enter("e")
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(15))

        XCTAssertEqual(tracker.peakConcurrency, 2, "Never exceeds maxConcurrent")
        XCTAssertEqual(tracker.startedCount, 2, "Queued jobs wait for a free slot")

        await gate.open()
        _ = await (taskA.value, taskB.value, taskC.value, taskD.value, taskE.value)

        XCTAssertEqual(tracker.peakConcurrency, 2)
        let order = tracker.startedOrder
        let indexE = try XCTUnwrap(order.firstIndex(of: "e"))
        let indexC = try XCTUnwrap(order.firstIndex(of: "c"))
        XCTAssertLessThan(indexE, indexC, "Most recently requested visible row runs before older queued rows")
    }

    func testCoordinatorDeduplicatesConcurrentRequestsForSameKey() async throws {
        let coordinator = RouteSnapshotCoordinator(maxConcurrent: 2)
        let gate = AsyncGate()
        let tracker = ConcurrencyTracker()
        let sample = solidImage()

        let first = Task {
            await coordinator.render(key: "dup") {
                tracker.enter("dup")
                await gate.wait()
                tracker.leave()
                return sample
            }
        }
        try await waitUntil { tracker.startedCount == 1 }

        let second = Task {
            await coordinator.render(key: "dup") {
                tracker.enter("dup-second")
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        await gate.open()

        let (img1, img2) = await (first.value, second.value)
        XCTAssertNotNil(img1)
        XCTAssertNotNil(img2)
        XCTAssertEqual(tracker.startedOrder, ["dup"], "Underlying render runs once for duplicate waiters")
    }

    func testCoordinatorCancelsQueuedAndInFlightJobsCleanly() async throws {
        let coordinator = RouteSnapshotCoordinator(maxConcurrent: 1)
        let gate = AsyncGate()
        let tracker = ConcurrencyTracker()
        let cancelledFlag = OSAllocatedUnfairLock(initialState: false)
        let sample = solidImage()

        // 1. Occupy the single slot with "busy", queue "skipped", cancel "skipped" before slot frees.
        let busy = Task {
            await coordinator.render(key: "busy") {
                tracker.enter("busy")
                await gate.wait()
                tracker.leave()
                return sample
            }
        }
        try await waitUntil { tracker.startedCount == 1 }

        let skipped = Task {
            await coordinator.render(key: "skipped") {
                tracker.enter("skipped")
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        skipped.cancel()
        let skippedResult = await skipped.value
        XCTAssertNil(skippedResult)

        await gate.open()
        _ = await busy.value
        XCTAssertFalse(tracker.startedOrder.contains("skipped"), "Cancelled queued job never invokes renderer")

        // 2. Shared in-flight job stays alive when only one of two waiters cancels.
        let sharedGate = AsyncGate()
        let w1 = Task {
            await coordinator.render(key: "shared") {
                tracker.enter("shared")
                await sharedGate.wait()
                tracker.leave()
                return sample
            }
        }
        try await waitUntil { tracker.startedOrder.contains("shared") }
        let w2 = Task {
            await coordinator.render(key: "shared") { sample }
        }
        try await Task.sleep(for: .milliseconds(15))
        w1.cancel()
        let r1 = await w1.value
        XCTAssertNil(r1)
        await sharedGate.open()
        let r2 = await w2.value
        XCTAssertNotNil(r2, "Remaining waiter still gets the image when sibling cancels")

        // 3. Single waiter cancelling an in-flight job cancels the underlying render task.
        let soloStarted = AsyncGate()
        let solo = Task {
            await coordinator.render(key: "solo") {
                await soloStarted.open()
                return await withTaskCancellationHandler {
                    try? await Task.sleep(for: .seconds(10))
                    return sample
                } onCancel: {
                    cancelledFlag.withLock { $0 = true }
                }
            }
        }
        await soloStarted.wait()
        solo.cancel()
        let soloResult = await solo.value
        XCTAssertNil(soloResult)
        try await waitUntil { cancelledFlag.withLock { $0 } }
    }

    func testCoordinatorKeepInFlightOnCancelPersistsAndReusesRunningRender() async throws {
        let coordinator = RouteSnapshotCoordinator(maxConcurrent: 1)
        let started = AsyncGate()
        let release = AsyncGate()
        let tracker = ConcurrencyTracker()
        let completedCount = OSAllocatedUnfairLock(initialState: 0)
        let sample = solidImage(.systemGreen)

        let firstWaiter = Task {
            await coordinator.render(
                key: "in-flight",
                priority: .foreground,
                keepInFlightOnCancel: true,
                onComplete: { _ in completedCount.withLock { $0 += 1 } }
            ) {
                tracker.enter("in-flight")
                await started.open()
                await release.wait()
                tracker.leave()
                return sample
            }
        }
        await started.wait()

        // Queued job (not yet started) still cancels cleanly even with keepInFlightOnCancel.
        let queued = Task {
            await coordinator.render(
                key: "queued",
                priority: .foreground,
                keepInFlightOnCancel: true
            ) {
                tracker.enter("queued")
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        queued.cancel()
        let queuedResult = await queued.value
        XCTAssertNil(queuedResult)

        // Cancel the initial waiter once the render is already running.
        firstWaiter.cancel()
        let firstResult = await firstWaiter.value
        XCTAssertNil(firstResult)

        // Returning waiter re-attaches to the running job without invoking the renderer twice.
        let returningWaiter = Task {
            await coordinator.render(
                key: "in-flight",
                priority: .foreground,
                keepInFlightOnCancel: true,
                onComplete: { _ in completedCount.withLock { $0 += 1 } }
            ) {
                tracker.enter("in-flight-duplicate")
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        await release.open()

        let returned = await returningWaiter.value
        XCTAssertNotNil(returned)
        XCTAssertEqual(tracker.startedOrder, ["in-flight"], "Queued job never ran and in-flight render was not duplicated")
        XCTAssertEqual(completedCount.withLock { $0 }, 1, "onComplete runs once per render")
    }

    func testCoordinatorCancelAllCancelsKeepInFlightJobsAndSuppressesOnComplete() async throws {
        let coordinator = RouteSnapshotCoordinator(maxConcurrent: 1)
        let started = AsyncGate()
        let cancelledFlag = OSAllocatedUnfairLock(initialState: false)
        let completedCount = OSAllocatedUnfairLock(initialState: 0)
        let sample = solidImage()

        let waiter = Task {
            await coordinator.render(
                key: "serverA:1:drive:1",
                priority: .foreground,
                keepInFlightOnCancel: true,
                onComplete: { _ in completedCount.withLock { $0 += 1 } }
            ) {
                await started.open()
                return await withTaskCancellationHandler {
                    try? await Task.sleep(for: .seconds(10))
                    return sample
                } onCancel: {
                    cancelledFlag.withLock { $0 = true }
                }
            }
        }
        await started.wait()
        waiter.cancel()
        _ = await waiter.value

        await coordinator.cancelAll(matchingPrefix: "serverA:")
        try await waitUntil { cancelledFlag.withLock { $0 } }
        XCTAssertEqual(completedCount.withLock { $0 }, 0)
    }

    func testCoordinatorForegroundPreemptsAndPromotesBackgroundJobs() async throws {
        let coordinator = RouteSnapshotCoordinator(maxConcurrent: 3, maxBackgroundConcurrent: 1)
        let bgGate = AsyncGate()
        let fgGate = AsyncGate()
        let tracker = ConcurrencyTracker()
        let sample = solidImage()

        let bg1 = Task {
            await coordinator.render(key: "bg1", priority: .background) {
                tracker.enter("bg1")
                await bgGate.wait()
                tracker.leave()
                return sample
            }
        }
        try await waitUntil { tracker.startedOrder == ["bg1"] }

        let bg2 = Task {
            await coordinator.render(key: "bg2", priority: .background) {
                tracker.enter("bg2")
                tracker.leave()
                return sample
            }
        }
        let bg3 = Task {
            await coordinator.render(key: "bg3", priority: .background) {
                tracker.enter("bg3")
                await fgGate.wait()
                tracker.leave()
                return sample
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(tracker.startedOrder, ["bg1"], "Background concurrency stays bounded at 1")

        // Foreground row starts immediately in a spare slot without waiting on bg1.
        let fg1 = Task {
            await coordinator.render(key: "fg1", priority: .foreground) {
                tracker.enter("fg1")
                await fgGate.wait()
                tracker.leave()
                return sample
            }
        }
        try await waitUntil { tracker.startedOrder.contains("fg1") }

        // Requesting queued bg3 from foreground promotes it ahead of bg2 immediately.
        let fgPromote = Task {
            await coordinator.render(key: "bg3", priority: .foreground) {
                tracker.enter("bg3-dup")
                tracker.leave()
                return sample
            }
        }
        try await waitUntil { tracker.startedOrder.contains("bg3") }
        XCTAssertFalse(tracker.startedOrder.contains("bg2"), "Promoted bg3 jumps ahead of queued bg2")

        await fgGate.open()
        await bgGate.open()
        _ = await (bg1.value, bg2.value, bg3.value, fg1.value, fgPromote.value)
        XCTAssertEqual(Set(tracker.startedOrder), Set(["bg1", "bg2", "bg3", "fg1"]))
    }

    func testPrewarmerSkipsCachedAndShortRoutesAndPersistsRenderedDrives() async {
        let cache = RouteSnapshotCache(directory: tempDirectory, memoryCountLimit: 20, diskFileLimit: 20)
        let coordinator = RouteSnapshotCoordinator(maxConcurrent: 2, maxBackgroundConcurrent: 1)
        let renderedSizes = OSAllocatedUnfairLock(initialState: [Int]())
        let sample = solidImage(.systemTeal)
        let prewarmer = RouteThumbnailPrewarmer(
            cache: cache,
            coordinator: coordinator,
            renderer: { route, _, _ in
                renderedSizes.withLock { $0.append(route.count) }
                return sample
            }
        )

        let server = UUID()
        let cachedKey = DriveRecord.key(serverID: server, carID: 1, id: 1)
        let missingKey = DriveRecord.key(serverID: server, carID: 1, id: 2)
        let shortKey = DriveRecord.key(serverID: server, carID: 1, id: 3)

        let preseededImageKey = RouteSnapshotCache.cacheKey(
            recordKey: cachedKey,
            size: RouteThumbnailPrewarmer.listThumbnailSize,
            isDark: false
        )
        await cache.storeAndPersist(sample, forKey: preseededImageKey)
        cache.clearMemory()

        let candidates = [
            RouteThumbnailPrewarmer.Candidate(cacheKey: cachedKey, driveID: 1),
            RouteThumbnailPrewarmer.Candidate(cacheKey: missingKey, driveID: 2),
            RouteThumbnailPrewarmer.Candidate(cacheKey: shortKey, driveID: 3)
        ]
        let count = await prewarmer.prewarm(candidates: candidates, isDark: false) { candidate in
            switch candidate.driveID {
            case 2:
                return [
                    CoordinateDTO(latitude: 37.38, longitude: -122.08),
                    CoordinateDTO(latitude: 37.39, longitude: -122.07)
                ]
            case 3:
                return [CoordinateDTO(latitude: 37.38, longitude: -122.08)]
            default:
                return [
                    CoordinateDTO(latitude: 37.38, longitude: -122.08),
                    CoordinateDTO(latitude: 37.40, longitude: -122.06)
                ]
            }
        }

        XCTAssertEqual(count, 1)
        XCTAssertEqual(renderedSizes.withLock { $0 }, [2])

        let missingImageKey = RouteSnapshotCache.cacheKey(
            recordKey: missingKey,
            size: RouteThumbnailPrewarmer.listThumbnailSize,
            isDark: false
        )
        cache.clearMemory()
        let restored = await cache.cachedImage(forKey: missingImageKey, persistable: true)
        XCTAssertNotNil(restored, "Prewarmed thumbnail persists to disk")
    }

    // MARK: - DriveDetailBatcher (Coalescing, Cancellation, Prefetch Dedup)

    func testBatcherCoalescesConcurrentRowRequestsIntoOneBatch() async throws {
        let batcher = DriveDetailBatcher(coalesceWindow: .milliseconds(30), maxBatchSize: 20)
        let api = BatchTestAPI()
        let serverID = UUID()
        let persistCalls = OSAllocatedUnfairLock(initialState: 0)

        let results = await withTaskGroup(of: DriveDetailResult?.self) { group in
            for driveID in 11...15 {
                group.addTask {
                    await batcher.fetch(serverID: serverID, carID: 1, driveID: driveID, client: api) { _ in
                        persistCalls.withLock { $0 += 1 }
                    }
                }
            }
            var collected: [DriveDetailResult?] = []
            for await result in group { collected.append(result) }
            return collected
        }

        let ids = Set(results.compactMap { $0?.drive.driveId })
        XCTAssertEqual(ids, Set(11...15))
        XCTAssertEqual(api.batches.count, 1, "Five neighbouring rows merge into one batch request")
        XCTAssertEqual(Set(api.batches[0]), Set(11...15))
        XCTAssertEqual(persistCalls.withLock { $0 }, 1, "Batch is persisted once")
    }

    func testBatcherDropsCancelledPendingDriveBeforeSendingRequest() async throws {
        let batcher = DriveDetailBatcher(coalesceWindow: .milliseconds(60), maxBatchSize: 20)
        let api = BatchTestAPI()
        let serverID = UUID()

        let kept = Task {
            await batcher.fetch(serverID: serverID, carID: 1, driveID: 21, client: api) { _ in }
        }
        let dropped = Task {
            await batcher.fetch(serverID: serverID, carID: 1, driveID: 22, client: api) { _ in }
        }

        try await Task.sleep(for: .milliseconds(10))
        dropped.cancel()
        let droppedResult = await dropped.value
        let keptResult = await kept.value

        XCTAssertNil(droppedResult)
        XCTAssertEqual(keptResult?.drive.driveId, 21)
        XCTAssertEqual(api.batches, [[21]], "Cancelled pending row is removed before flush")
    }

    func testBatcherDeduplicatesAgainstInFlightPrefetch() async throws {
        let batcher = DriveDetailBatcher(coalesceWindow: .milliseconds(20), maxBatchSize: 20)
        let gate = AsyncGate()
        let started = AsyncGate()
        let api = BatchTestAPI(onBatch: {
            await started.open()
            await gate.wait()
        })
        let serverID = UUID()

        let prefetchTask = Task {
            await batcher.prefetch(serverID: serverID, carID: 1, driveIDs: [31, 32, 33], client: api) { _ in }
        }
        await started.wait()

        // Row 32 enters the viewport while the background prefetch is still in flight.
        let rowTask = Task {
            await batcher.fetch(serverID: serverID, carID: 1, driveID: 32, client: api) { _ in }
        }
        try await Task.sleep(for: .milliseconds(40))
        await gate.open()

        let prefetched = await prefetchTask.value
        let rowResult = await rowTask.value

        XCTAssertEqual(prefetched.map(\.drive.driveId), [31, 32, 33])
        XCTAssertEqual(rowResult?.drive.driveId, 32)
        XCTAssertEqual(api.batches, [[31, 32, 33]], "List row shares the in-flight prefetch instead of requesting again")
    }

    func testBatcherSeparatesVehiclesIntoDistinctBatches() async {
        let batcher = DriveDetailBatcher(coalesceWindow: .milliseconds(25), maxBatchSize: 20)
        let api = BatchTestAPI()
        let serverID = UUID()

        async let car1 = batcher.fetch(serverID: serverID, carID: 1, driveID: 5, client: api) { _ in }
        async let car2 = batcher.fetch(serverID: serverID, carID: 2, driveID: 5, client: api) { _ in }
        let (r1, r2) = await (car1, car2)

        XCTAssertEqual(r1?.drive.driveId, 5)
        XCTAssertEqual(r2?.drive.driveId, 5)
        XCTAssertEqual(api.carBatches.count, 2)
        XCTAssertEqual(Set(api.carBatches.map(\.carID)), Set([1, 2]))
    }

    // MARK: - Lightweight Route Decoding & Preview Cleanup

    func testRouteExtractionReadsBinarySamplesAndRejectsLegacyJSON() async throws {
        let bytes = try WireFixtures.reply("""
        {"data":{"drive":{"id":1,"samples":[
          {"latitude":37.3861,"longitude":-122.0839},
          {"latitude":37.3961},
          {"latitude":37.4061,"longitude":-122.0639}
        ]}}}
        """)
        let route = await HistoryPreviews.route(from: bytes)
        XCTAssertEqual(route, [
            CoordinateDTO(latitude: 37.3861, longitude: -122.0839),
            CoordinateDTO(latitude: 37.4061, longitude: -122.0639)
        ])
        let legacy = await HistoryPreviews.route(from: Data(#"{"driveDetails":[{"latitude":1,"longitude":2}]}"#.utf8))
        XCTAssertTrue(legacy.isEmpty)
    }

    func testHistoryPreviewsRemovesOnlyMatchingServer() {
        let serverA = UUID()
        let serverB = UUID()
        let keyA = DriveRecord.key(serverID: serverA, carID: 1, id: 1)
        let keyB = DriveRecord.key(serverID: serverB, carID: 1, id: 1)
        let coords = [
            CoordinateDTO(latitude: 37.38, longitude: -122.08),
            CoordinateDTO(latitude: 37.40, longitude: -122.06)
        ]

        HistoryPreviews.shared.store(route: coords, for: keyA)
        HistoryPreviews.shared.store(route: coords, for: keyB)
        defer { HistoryPreviews.shared.removeAll() }

        HistoryPreviews.shared.remove(serverID: serverA)
        XCTAssertNil(HistoryPreviews.shared.route(for: keyA))
        XCTAssertEqual(HistoryPreviews.shared.route(for: keyB), coords)
    }

    // MARK: - DriveRepository.keepBatch

    func testKeepBatchPersistsEndedDrivesSkipsInProgressAndPreservesFullCopies() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let serverID = UUID()

        // Pre-seed drive 1 as a full copy.
        let fullDrive1 = DriveDetailResult(drive: BatchTestAPI.drive(1, samples: 5, ended: true), isSampled: false)
        _ = await repository.keepBatch([fullDrive1], serverID: serverID, carID: 1)

        // Attempt to batch-keep: sampled drive 1 (must NOT downgrade), ended sampled drive 2, in-progress drive 3.
        let batch = [
            DriveDetailResult(drive: BatchTestAPI.drive(1, samples: 2, ended: true), isSampled: true),
            DriveDetailResult(drive: BatchTestAPI.drive(2, samples: 2, ended: true), isSampled: true),
            DriveDetailResult(drive: BatchTestAPI.drive(3, samples: 2, ended: false), isSampled: true)
        ]
        let written = await repository.keepBatch(batch, serverID: serverID, carID: 1)
        XCTAssertEqual(written, 1, "Only drive 2 is newly written")

        let offline = BatchTestAPI(isDown: true)
        let drive1 = try await repository.detail(client: offline, serverID: serverID, carID: 1, driveID: 1)
        XCTAssertFalse(drive1.isSampled)
        XCTAssertEqual(drive1.drive.driveDetails.count, 5, "Existing full drive is never downgraded")

        let drive2 = try await repository.detail(client: offline, serverID: serverID, carID: 1, driveID: 2)
        XCTAssertTrue(drive2.isSampled)
        XCTAssertEqual(drive2.drive.driveDetails.count, 2)

        XCTAssertNil(repository.cachedDetailPayload(serverID: serverID, carID: 1, driveID: 3), "In-progress drive is not kept")
    }

    // MARK: - scaledToFillFrame

    func testScaledToFillFrameNeverExpandsBeyondProposedBounds() {
        func bitmap(width: CGFloat, height: CGFloat) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { ctx in
                UIColor.systemBlue.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        func measured(_ image: UIImage, height: CGFloat, in container: CGSize) -> CGSize {
            let view = Image(uiImage: image)
                .resizable()
                .scaledToFillFrame()
                .frame(height: height)
                .frame(maxWidth: .infinity)
            return UIHostingController(rootView: view).sizeThatFits(in: container)
        }

        let wideInNarrow = measured(bitmap(width: 688, height: 260), height: 260, in: CGSize(width: 361, height: 852))
        XCTAssertEqual(wideInNarrow.width, 361, accuracy: 0.5)
        XCTAssertEqual(wideInNarrow.height, 260, accuracy: 0.5)

        let tallInWide = measured(bitmap(width: 200, height: 600), height: 150, in: CGSize(width: 688, height: 393))
        XCTAssertEqual(tallInWide.width, 688, accuracy: 0.5)
        XCTAssertEqual(tallInWide.height, 150, accuracy: 0.5)
    }

    // MARK: - Helpers

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            if clock.now >= deadline {
                XCTFail("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

private final class ConcurrencyTracker: @unchecked Sendable {
    private struct State: Sendable {
        var current = 0
        var peak = 0
        var started: [String] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var peakConcurrency: Int { state.withLock { $0.peak } }
    var startedCount: Int { state.withLock { $0.started.count } }
    var startedOrder: [String] { state.withLock { $0.started } }

    func enter(_ label: String) {
        state.withLock { state in
            state.current += 1
            state.peak = max(state.peak, state.current)
            state.started.append(label)
        }
    }

    func leave() {
        state.withLock { $0.current -= 1 }
    }
}

private final class BatchTestAPI: VehicleDataAPI, @unchecked Sendable {
    struct CarBatch: Equatable {
        let carID: Int
        let ids: [Int]
    }

    private let lock = NSLock()
    private let isDown: Bool
    private let onBatch: (@Sendable () async -> Void)?
    private var recorded: [CarBatch] = []

    init(isDown: Bool = false, onBatch: (@Sendable () async -> Void)? = nil) {
        self.isDown = isDown
        self.onBatch = onBatch
    }

    var batches: [[Int]] { lock.withLock { recorded.map(\.ids) } }
    var carBatches: [CarBatch] { lock.withLock { recorded } }

    static func drive(_ id: Int, samples: Int = 2, ended: Bool = true) -> DriveDetailDTO {
        DriveDetailDTO(
            driveId: id,
            startDate: FlexibleDate(Date(timeIntervalSince1970: 1_000)),
            endDate: ended ? FlexibleDate(Date(timeIntervalSince1970: 2_000)) : nil,
            startAddress: nil,
            endAddress: nil,
            odometerDetails: nil,
            durationMin: 15,
            durationStr: nil,
            speedMax: nil,
            speedAvg: nil,
            energyConsumedNet: nil,
            consumptionNet: nil,
            driveDetails: (0..<samples).map { idx in
                DrivePointDTO(
                    detailId: idx,
                    date: nil,
                    latitude: 37.38 + Double(idx) * 0.01,
                    longitude: -122.08 + Double(idx) * 0.01,
                    speed: nil,
                    power: nil,
                    odometer: nil,
                    batteryLevel: nil,
                    elevation: nil,
                    climateInfo: nil
                )
            }
        )
    }

    func drives(carID: Int, ids: [Int], detail: DriveDetailMode) async throws -> [DriveDetailResult] {
        lock.withLock { recorded.append(CarBatch(carID: carID, ids: ids)) }
        if let onBatch { await onBatch() }
        if isDown { throw ClientError.transport }
        return ids.map { DriveDetailResult(drive: Self.drive($0), isSampled: detail == .sampled) }
    }

    func drive(carID: Int, driveID: Int, detail: DriveDetailMode) async throws -> DriveDetailResult {
        if isDown { throw ClientError.transport }
        return DriveDetailResult(drive: Self.drive(driveID), isSampled: detail == .sampled)
    }

    func drive(carID: Int, driveID: Int) async throws -> DriveDataDTO { throw ClientError.notFound }
    func drives(carID: Int, page: Int, show: Int, filter: DateRangeFilter) async throws -> DrivesDataDTO { throw ClientError.notFound }
    func ping() async throws {}
    func cars() async throws -> CarsDataDTO { throw ClientError.notFound }
    func car(carID: Int) async throws -> CarsDataDTO { throw ClientError.notFound }
    func status(carID: Int) async throws -> StatusDataDTO { throw ClientError.notFound }
    func charges(carID: Int, page: Int, show: Int, filter: DateRangeFilter) async throws -> ChargesDataDTO { throw ClientError.notFound }
    func charge(carID: Int, chargeID: Int) async throws -> ChargeDataDTO { throw ClientError.notFound }
    func currentCharge(carID: Int) async throws -> ChargeDataDTO { throw ClientError.notFound }
    func batteryHealth(carID: Int) async throws -> BatteryHealthDataDTO { throw ClientError.notFound }
    func updates(carID: Int) async throws -> UpdatesDataDTO { throw ClientError.notFound }
    func globalSettings() async throws -> GlobalSettingsDataDTO { throw ClientError.notFound }
}
