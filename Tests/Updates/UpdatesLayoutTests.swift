import XCTest
import SwiftUI
import UIKit
@testable import ryP0

// MARK: - Updates Layout Tests

final class UpdatesLayoutTests: XCTestCase {

    // MARK: - Test cases

    func testUpdatesFilterTransitionHonorsReduceMotion() {
        XCTAssertNil(UpdatesFilterTransition.animation(reduceMotion: true))
        XCTAssertNotNil(UpdatesFilterTransition.animation(reduceMotion: false))
    }

    @MainActor func testInstalledListDoesNotEagerlyBuildUnusedReleaseRows() async throws {
        let fixture = try await makeFixture()
        var feedBuilds = 0
        _ = UpdatesListContent(store: fixture.store, showsInstalled: true, query: .constant("")) {
            Text("Installed Apps")
        } feedRows: { _ in
            let _ = { feedBuilds += 1 }()
            Section { Text("Latest Updates") }
        }
        XCTAssertEqual(feedBuilds, 0, "Visiting Installed Apps must not construct the hidden release feed.")
    }

    @MainActor func testInternalFiltersPreserveTheSingleListSelectorAndPS3Background() async throws {
        let fixture = try await makeFixture()
        let clock = ThemeMotionClock()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        clock.setRunning(true, at: start)
        clock.setRunning(false, at: start.addingTimeInterval(15))
        let phase = clock.phase(at: .now)
        let screen = try show(fixture, appearance: .ps3, ps3Clock: clock)
        defer { screen.close() }
        try await settle(screen)
        let originalList = try nativeList(in: screen.host.view)
        let originalRefresh = try XCTUnwrap(originalList.refreshControl)
        let originalSelector = try segment(in: screen.host.view)
        let originalProbe = try backgroundProbe(in: screen)
        let originalViewport = originalProbe.convert(originalProbe.bounds, to: screen.window)
        let originalWindow = screen.window.bounds
        for index in [0, 1, 2, 0] {
            let selector = try segment(in: screen.host.view)
            selector.selectedSegmentIndex = index
            selector.sendActions(for: .valueChanged)
            for (stage, delay) in [("during", 50), ("settled", 300)] {
                try await Task.sleep(for: .milliseconds(delay))
                screen.host.view.layoutIfNeeded()
                let list = try nativeList(in: screen.host.view)
                let probe = try backgroundProbe(in: screen)
                let currentSelector = try segment(in: screen.host.view)
                XCTAssertTrue(list === originalList,
                              "Changing Updates filters must update one existing native List, not swap whole scroll hosts.")
                XCTAssertTrue(currentSelector === originalSelector,
                              "The segmented selector must not be torn down and reconstructed during a filter animation.")
                XCTAssertTrue(probe === originalProbe,
                              "One persistent PS3 canvas must remain behind the changing sections.")
                XCTAssertTrue(list.refreshControl === originalRefresh)
                XCTAssertEqual(refreshOwners(in: screen.host.view).count, 1)
                XCTAssertEqual(screen.window.bounds, originalWindow)
                let viewport = probe.convert(probe.bounds, to: screen.window)
                XCTAssertEqual(viewport.minX, originalViewport.minX, accuracy: 0.5)
                XCTAssertEqual(viewport.minY, originalViewport.minY, accuracy: 0.5)
                XCTAssertEqual(viewport.width, originalViewport.width, accuracy: 0.5)
                XCTAssertEqual(viewport.height, originalViewport.height, accuracy: 0.5)
                XCTAssertEqual(clock.phase(at: .now), phase, accuracy: 0.000_001,
                               "Internal filter changes must not restart or alter the shared scene clock.")
                XCTAssertEqual(currentSelector.selectedSegmentIndex, index)
                attach(screen, name: "PS3-stable-filter-\(index)-\(stage)")
            }
        }
    }

    @MainActor func testReleaseContextRemainsUnclippedDuringFilterTransitions() async throws {
        let sourceName = "Community Releases — Independent Applications"
        let expectedText = "Latest release per app · \(sourceName)"
        for appearance in [AppAppearance.dark, .ps3] {
            let fixture = try await makeFixture(sourceName: sourceName)
            let screen = try show(fixture, appearance: appearance, tabIsActive: true)
            defer { screen.close() }
            try await settle(screen)
            let originalList = try nativeList(in: screen.host.view)
            let originalSelector = try segment(in: screen.host.view)
            let originalHeader = try XCTUnwrap(headerCell(containing: originalSelector))
            let initialHeaderHeight = originalHeader.bounds.height
            XCTAssertLessThanOrEqual(initialHeaderHeight, 84,
                                     "The normal-size Updates header must keep its compact selector and 44-point context slot.")
            for index in [1, 2] {
                let selector = try segment(in: screen.host.view)
                selector.selectedSegmentIndex = index
                selector.sendActions(for: .valueChanged)
                let started = ProcessInfo.processInfo.systemUptime
                for targetMilliseconds in [40, 100, 300] {
                    let remaining = Double(targetMilliseconds) / 1_000
                        - (ProcessInfo.processInfo.systemUptime - started)
                    if remaining > 0 {
                        try await Task.sleep(for: .milliseconds(Int(remaining * 1_000)))
                    }
                    screen.host.view.layoutIfNeeded()
                    let name = "\(appearance.title)-context-filter-\(index)-\(targetMilliseconds)ms"
                    attach(screen, name: name)
                    guard let context = accessibilityElement(identifier: "updates.releaseContext", in: screen.host.view)
                        ?? accessibilityElement(label: expectedText, in: screen.host.view) else {
                        attachAccessibilityTree(screen, name: name)
                        XCTFail("Latest and Favorites must expose the full release context during the transition.")
                        continue
                    }
                    let currentSelector = try segment(in: screen.host.view)
                    let currentList = try nativeList(in: screen.host.view)
                    let currentHeader = try XCTUnwrap(headerCell(containing: currentSelector))
                    let selectorFrame = currentSelector.convert(currentSelector.bounds, to: screen.window)
                    let headerFrame = currentHeader.convert(currentHeader.bounds, to: screen.window)
                    let listFrame = currentList.convert(currentList.bounds, to: screen.window)
                    let textFrame = screen.window.convert(context.accessibilityFrame, from: nil)
                    XCTAssertEqual(context.accessibilityLabel, expectedText)
                    XCTAssertTrue(currentList === originalList)
                    XCTAssertTrue(currentSelector === originalSelector)
                    XCTAssertEqual(currentSelector.selectedSegmentIndex, index)
                    XCTAssertEqual(currentHeader.bounds.height, initialHeaderHeight, accuracy: 1,
                                   "The shared context slot must not shrink its clipping bounds during the crossfade.")
                    XCTAssertEqual(textFrame.minX, headerFrame.minX + 16, accuracy: 1,
                                   "The subtitle must retain its safe inset from the grouped row's rounded leading edge.")
                    XCTAssertGreaterThanOrEqual(textFrame.minY, selectorFrame.maxY + 4)
                    XCTAssertGreaterThanOrEqual(textFrame.minX, headerFrame.minX - 1)
                    XCTAssertLessThanOrEqual(textFrame.maxX, headerFrame.maxX + 1)
                    XCTAssertLessThanOrEqual(textFrame.maxY, headerFrame.maxY + 1,
                                             "The subtitle's final line must fit the ordinary scrolling header cell.")
                    XCTAssertGreaterThanOrEqual(textFrame.minX, listFrame.minX - 1)
                    XCTAssertLessThanOrEqual(textFrame.maxX, listFrame.maxX + 1)
                    XCTAssertGreaterThan(textFrame.width, 0)
                    // Compare using SwiftUI's actual text layout, not NSString's
                    // different leading/rounding metrics for a UIKit font.
                    let reference = UIHostingController(rootView: Text(expectedText)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.dynamicTypeSize, .large))
                    let required = reference.sizeThatFits(in: CGSize(
                        width: max(1, headerFrame.width - 32), height: 1_000))
                    XCTAssertGreaterThanOrEqual(textFrame.height + 1, required.height,
                                                "A long source name must wrap fully rather than lose text to the fade's clip.")
                    let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1_000
                    let diagnostic = XCTAttachment(string: "filter=\(index), targetMs=\(targetMilliseconds), actualMs=\(elapsed), text=\(textFrame), header=\(headerFrame), selector=\(selectorFrame), initialHeaderHeight=\(initialHeaderHeight), label=\(context.accessibilityLabel ?? "nil")")
                    diagnostic.name = "Release context transition geometry - \(name)"
                    diagnostic.lifetime = .keepAlways
                    add(diagnostic)
                }
            }
        }
    }

    @MainActor func testNativeSelectorKeepsSymmetricBreathingRoomInsideGroupedRow() async throws {
        for appearance in [AppAppearance.light, .dark, .aurora, .orbit, .ps3] {
            let fixture = try await makeFixture()
            for width in [CGFloat(320), CGFloat(393)] {
                let screen = try show(fixture, appearance: appearance, width: width)
                defer { screen.close() }
                try await settle(screen)
                let originalSelector = try segment(in: screen.host.view)
                let originalList = try nativeList(in: screen.host.view)
                let originalHeader = try XCTUnwrap(headerCell(containing: originalSelector))
                var expectedFrame: CGRect?
                for index in 0..<3 {
                    let selector = try await select(index, in: screen)
                    let header = try XCTUnwrap(headerCell(containing: selector))
                    let frame = selector.convert(selector.bounds, to: header)
                    let leading = frame.minX - header.bounds.minX
                    let trailing = header.bounds.maxX - frame.maxX
                    XCTAssertTrue(selector === originalSelector,
                                  "The native selector must stay mounted when changing its selected pill.")
                    XCTAssertTrue(header === originalHeader)
                    XCTAssertTrue(try nativeList(in: screen.host.view) === originalList)
                    XCTAssertEqual(selector.numberOfSegments, 3)
                    XCTAssertGreaterThanOrEqual(leading, 11,
                        "The picker must not touch the grouped row's rounded leading mask in \(appearance.title).")
                    XCTAssertGreaterThanOrEqual(trailing, 11,
                        "The picker must not touch the grouped row's rounded trailing mask in \(appearance.title).")
                    XCTAssertEqual(leading, trailing, accuracy: 1,
                                   "Both ends of the native capsule must have equal breathing room.")
                    XCTAssertGreaterThanOrEqual(frame.minY - header.bounds.minY, 3,
                        "A small top inset keeps the native pill clear of the grouped cell's corner mask.")
                    XCTAssertGreaterThan(frame.width, 0)
                    XCTAssertLessThanOrEqual(header.bounds.height, 84,
                        "Protecting the capsule ends must not restore the oversized header.")
                    assertCapsuleFitsClippingAncestors(selector)
                    if let expectedFrame {
                        XCTAssertEqual(frame.minX, expectedFrame.minX, accuracy: 1)
                        XCTAssertEqual(frame.minY, expectedFrame.minY, accuracy: 1)
                        XCTAssertEqual(frame.width, expectedFrame.width, accuracy: 1)
                        XCTAssertEqual(frame.height, expectedFrame.height, accuracy: 1)
                    } else { expectedFrame = frame }
                    attach(screen, name: "\(appearance.title)-selector-shape-\(Int(width))pt-filter-\(index)")
                }
                attach(screen, name: "\(appearance.title)-selector-shape-\(Int(width))pt")
            }
        }
    }

    @MainActor func testAllThreeFiltersKeepOneListAndTheSameNativeSelectorFrame() async throws {
        for appearance in [AppAppearance.dark, .ps3] {
            let fixture = try await makeFixture()
            let screen = try show(fixture, appearance: appearance)
            defer { screen.close() }
            try await settle(screen)
            var expectedFrame: CGRect?
            for index in 0..<3 {
                let selector = try await select(index, in: screen)
                let list = try nativeList(in: screen.host.view)
                list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: false)
                try await settle(screen)
                let currentSelector = try segment(in: screen.host.view)
                let frame = currentSelector.convert(currentSelector.bounds, to: screen.window)
                if let expectedFrame {
                    XCTAssertEqual(frame.minX, expectedFrame.minX, accuracy: 1)
                    XCTAssertEqual(frame.minY, expectedFrame.minY, accuracy: 1,
                                   "Changing the filter must not move the selector vertically in \(appearance.title).")
                    XCTAssertEqual(frame.width, expectedFrame.width, accuracy: 1)
                    XCTAssertEqual(frame.height, expectedFrame.height, accuracy: 1)
                } else { expectedFrame = frame }
                XCTAssertEqual(selector.numberOfSegments, 3)
                XCTAssertTrue(isDescendant(currentSelector, of: list),
                              "The selector must be owned by the same scrolling list as the page content.")
                XCTAssertEqual(refreshOwners(in: screen.host.view).count, 1)
                XCTAssertNotNil(list.refreshControl)
                XCTAssertLessThanOrEqual(list.contentSize.width, list.bounds.width + 1)
                let navigation = try navigation(in: screen.host)
                XCTAssertEqual(navigation.topViewController?.navigationItem.title, "Updates")
                XCTAssertTrue(navigation.navigationBar.prefersLargeTitles)
                XCTAssertNotEqual(navigation.topViewController?.navigationItem.largeTitleDisplayMode, .never)
                attach(screen, name: "\(appearance.title)-filter-\(index)-top")
            }
        }
    }

    @MainActor func testSelectorAndContainerScrollAwayAndUpdatesTitleCollapsesNatively() async throws {
        let fixture = try await makeFixture()
        let screen = try show(fixture, appearance: .ps3)
        defer { screen.close() }
        try await settle(screen)
        for index in 0..<3 {
            // A real user first scrolls the persistent list back to its
            // selector. Sending valueChanged to an offscreen picker instead
            // lets UICollectionView preserve a mid-list diff anchor that this
            // interaction could never produce from the visible interface.
            let previousList = try nativeList(in: screen.host.view)
            if index > 0 {
                previousList.setContentOffset(CGPoint(x: 0, y: -previousList.adjustedContentInset.top), animated: true)
                try await Task.sleep(for: .milliseconds(400))
                try await settle(screen)
            }
            let selectorBeforeSelection = try segment(in: screen.host.view)
            let navigationBeforeSelection = try navigation(in: screen.host)
            XCTAssertTrue(isVisibleInContent(selectorBeforeSelection, list: previousList,
                navigation: navigationBeforeSelection, window: screen.window),
                "Return the real scrolling selector onscreen before changing its filter.")
            _ = try await select(index, in: screen)
            let list = try nativeList(in: screen.host.view)
            // A filter can inherit UIKit's compact navigation state. Returning
            // through a small native top bounce gives the large title the same
            // opportunity to expand as a user's pull, without changing insets
            // or manufacturing any navigation-bar geometry.
            list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top - 80), animated: true)
            try await Task.sleep(for: .milliseconds(400))
            screen.host.view.layoutIfNeeded()
            list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: true)
            try await Task.sleep(for: .milliseconds(400))
            try await settle(screen)
            let selector = try segment(in: screen.host.view)
            let navigation = try navigation(in: screen.host)
            let expandedHeight = navigation.navigationBar.bounds.height
            let topDiagnostics = XCTAttachment(string: "filter=\(index), selectedSegment=\(selector.selectedSegmentIndex), offset=\(list.contentOffset), inset=\(list.adjustedContentInset), content=\(list.contentSize), viewport=\(list.bounds), selector=\(selector.convert(selector.bounds, to: screen.window)), navigation=\(navigation.navigationBar.convert(navigation.navigationBar.bounds, to: screen.window)), selectorAttached=\(selector.window === screen.window)")
            topDiagnostics.name = "Updates returned-top geometry before visibility assertion - filter \(index)"
            topDiagnostics.lifetime = .keepAlways
            add(topDiagnostics)
            attach(screen, name: "PS3-filter-\(index)-returned-top")
            XCTAssertTrue(isVisibleInContent(selector, list: list, navigation: navigation, window: screen.window))
            if index == 0 {
                XCTAssertNotNil(containerElement(in: screen.host.view))
            }
            XCTAssertGreaterThan(list.contentSize.height, list.bounds.height + 500,
                                 "Each fixture filter must contain real rows beyond the header.")
            let refresh = try XCTUnwrap(list.refreshControl)
            let available = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
            list.setContentOffset(CGPoint(x: 0, y: min(650, available)), animated: true)
            try await Task.sleep(for: .milliseconds(400))
            try await settle(screen)
            XCTAssertGreaterThan(list.contentOffset.y, 200)
            XCTAssertFalse(isVisibleInContent(selector, list: list, navigation: navigation, window: screen.window),
                           "The selector must scroll offscreen rather than pinning above the content.")
            if let container = containerElement(in: screen.host.view) {
                XCTAssertFalse(isAccessibilityElementVisible(container, list: list, navigation: navigation, window: screen.window),
                               "The container control must scroll away with the selector.")
            }
            XCTAssertEqual(navigation.topViewController?.navigationItem.title, "Updates")
            let collapsedHeight = navigation.navigationBar.bounds.height
            XCTAssertLessThanOrEqual(collapsedHeight, 56,
                                     "Every filter must finish with the native compact title, without an empty large-title gap.")
            if index == 0 || expandedHeight > 66 {
                XCTAssertLessThan(collapsedHeight, expandedHeight - 10,
                                  "An expanded system large title must collapse when its list scrolls.")
            } else {
                XCTAssertLessThanOrEqual(expandedHeight, 56,
                    "UIKit may retain an already compact title when changing filters; it must not grow an intermediate header gap.")
            }
            XCTAssertTrue(list.refreshControl === refresh)
            XCTAssertEqual(refreshOwners(in: screen.host.view).count, 1)
            let diagnostics = XCTAttachment(string: "filter=\(index), expandedBar=\(expandedHeight), collapsedBar=\(navigation.navigationBar.bounds.height), offset=\(list.contentOffset), inset=\(list.adjustedContentInset), content=\(list.contentSize), viewport=\(list.bounds), title=\(navigation.topViewController?.navigationItem.title ?? "nil")")
            diagnostics.name = "Updates native scroll geometry - filter \(index)"
            diagnostics.lifetime = .keepAlways
            add(diagnostics)
            attach(screen, name: "PS3-filter-\(index)-scrolled")
        }
    }

    @MainActor func testRemovedInstalledStatusPreservesRefreshAndConnectionControls() async throws {
        for container in [InstalledAppContainer.liveContainer, .zContainer] {
            for connected in [true, false] {
                let fixture = try await makeFixture(container: container, connected: connected)
                let screen = try show(fixture, appearance: .dark)
                defer { screen.close() }
                try await settle(screen)
                let list = try nativeList(in: screen.host.view)
                let refresh = try XCTUnwrap(list.refreshControl)
                XCTAssertTrue(refresh.isEnabled)
                XCTAssertEqual(refreshOwners(in: screen.host.view).count, 1)
                let labels = accessibilityNodes(in: screen.host.view).compactMap(\.accessibilityLabel)
                XCTAssertNil(accessibilityElement(identifier: "updates.installed.status", in: screen.host.view))
                XCTAssertFalse(labels.contains { label in
                    label.hasPrefix("\(fixture.store.updateCount) updates available")
                        || label.hasPrefix("Installed App Updates")
                        || label.hasPrefix("Checking updates…")
                        || label.hasPrefix("Checked ")
                }, "The redundant installed-status card must not remain as a visible or accessible row.")
                for footer in ["Checks apps in the current \(container.title) and its shared folder.",
                               "Checks apps in your linked \(container.title) folder against your sources."] {
                    XCTAssertFalse(labels.contains { $0.contains(footer) },
                                   "Removing the status card must also remove its explanatory footer.")
                }
                XCTAssertNotNil(containerElement(in: screen.host.view))
                XCTAssertNotNil(accessibilityElement(label: "Installation Location Settings", in: screen.host.view),
                                "Folder connection settings must remain available in the navigation bar.")
                if connected {
                    XCTAssertTrue(fixture.store.canScan)
                    XCTAssertTrue(fixture.store.usingHostedFolders)
                    XCTAssertEqual(fixture.store.updateCount, 20)
                    XCTAssertNotNil(fixture.store.lastCheckedAt)
                } else {
                    XCTAssertFalse(fixture.store.canScan)
                    XCTAssertFalse(fixture.store.usingHostedFolders)
                    XCTAssertNil(fixture.store.lastCheckedAt)
                    XCTAssertNotNil(accessibilityElement(label: "Installation Locations", in: screen.host.view),
                                    "A disconnected container must open the shared installation locations screen.")
                    XCTAssertNil(accessibilityElement(label: "Connect \(container.title)", in: screen.host.view))
                }
                attachAccessibilityTree(screen, name: "\(container.rawValue)-\(connected ? "connected" : "empty")")
                attach(screen, name: "\(container.rawValue)-\(connected ? "connected" : "empty")")
            }
        }
    }

    @MainActor func testDeviceUpdatesUseAutomaticScanAndTrollStoreAction() async throws {
        let fixture = try await makeFixture(container: .onDevice)
        XCTAssertEqual(fixture.store.updateCount, 20)
        XCTAssertTrue(fixture.store.canAutomaticallyScanDevice)
        let screen = try show(fixture, appearance: .dark)
        defer { screen.close() }
        try await settle(screen)
        XCTAssertNotNil(containerElement(in: screen.host.view))
        XCTAssertNil(accessibilityElement(label: "Device App Tracking", in: screen.host.view),
                        "Device setup belongs in Installation Locations, not above installed app updates.")
        let entry = try XCTUnwrap(fixture.store.entries.first)
        XCTAssertEqual(entry.installed.trackingOrigin, .trollStoreScan)
        let list = try nativeList(in: screen.host.view)
        list.setContentOffset(CGPoint(x: 0, y: max(-list.adjustedContentInset.top,
            list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)), animated: false)
        try await settle(screen)
        let labels = accessibilityNodes(in: screen.host.view).compactMap { $0.accessibilityLabel }
        XCTAssertNotNil(accessibilityElement(label: "Update with TrollStore", in: screen.host.view))
        XCTAssertTrue(labels.contains { $0.contains("Installed: 1.0") && $0.contains("Available: 2.0") })
        XCTAssertTrue(labels.contains { $0.contains("Location: On Device — TrollStore") })
        XCTAssertFalse(labels.contains { $0.localizedCaseInsensitiveContains("manual") })
        XCTAssertNil(accessibilityElement(label: "Edit Installed Version", in: screen.host.view))
        attach(screen, name: "TrollStore-automatic-device-update")
    }

    @MainActor func testAllLocationsShowsOneCompactConnectionCardAndOpensInstallationLocations() async throws {
        let live = try await makeFixture(container: .liveContainer, connected: false)
        let z = try await makeFixture(container: .zContainer, connected: false)
        let device = try await makeFixture(container: .onDevice, connected: false)
        await device.store.refresh(sources: device.catalog.sources)
        let containers = InstalledAppContainersStore(liveContainer: live.store, zContainer: z.store, onDevice: device.store)
        let screen = try show(live, appearance: .ps3, containers: containers)
        defer { screen.close() }
        try await settle(screen)
        let picker = try XCTUnwrap(containerElement(in: screen.host.view))
        XCTAssertTrue(picker.accessibilityValue?.hasPrefix("All Locations") == true)
        let labels = accessibilityNodes(in: screen.host.view).compactMap { $0.accessibilityLabel }
        XCTAssertTrue(labels.contains("Connect Your Apps"))
        for removed in ["On Device — TrollStore", "Device App Tracking", "Connect LiveContainer", "Connect zContainer"] {
            XCTAssertFalse(labels.contains(removed), "Updates must not repeat per-location setup: \(removed)")
        }
        XCTAssertFalse(labels.contains { $0.contains("TrollStore edition") || $0.contains("Automatic tracking is unavailable") })
        let list = try nativeList(in: screen.host.view)
        let selector = try segment(in: screen.host.view)
        let header = try XCTUnwrap(headerCell(containing: selector))
        let headerFrame = header.convert(header.bounds, to: screen.window)
        let cards = list.visibleCells.filter { $0 !== header && $0.frame.height > 1 }
        XCTAssertEqual(cards.count, 1, "All Locations must show one connection card, not three setup sections.")
        if let card = cards.first {
            let frame = card.convert(card.bounds, to: screen.window)
            XCTAssertLessThanOrEqual(frame.minY - headerFrame.maxY, 24,
                                     "The empty connection card must follow the picker without a location heading gap.")
        }
        attach(screen, name: "All-Locations-single-connection-card")
        let link = try XCTUnwrap(accessibilityElement(identifier: "updates.connectLocations", in: screen.host.view)
            ?? accessibilityElement(label: "Installation Locations", in: screen.host.view))
        XCTAssertTrue(link.accessibilityActivate(), "The connection card must support navigation through its public action.")
        try await Task.sleep(for: .milliseconds(450))
        screen.host.view.layoutIfNeeded()
        let navigation = try navigation(in: screen.host)
        XCTAssertEqual(navigation.topViewController?.navigationItem.title, "Installation Locations")
        let destinationLabels = accessibilityNodes(in: screen.host.view).compactMap { $0.accessibilityLabel }
        for location in InstalledAppContainer.allCases {
            XCTAssertTrue(destinationLabels.contains { $0 == location.title || $0.hasPrefix(location.title + ",") },
                          "Installation Locations must expose \(location.title).")
        }
        attach(screen, name: "All-Locations-connection-destination")
    }

    @MainActor func testAllLocationsWithInstalledAppsDoesNotShowUnavailableLocationSetup() async throws {
        let live = try await makeFixture(container: .liveContainer)
        let z = try await makeFixture(container: .zContainer, connected: false)
        let device = try await makeFixture(container: .onDevice, connected: false)
        await device.store.refresh(sources: device.catalog.sources)
        let containers = InstalledAppContainersStore(liveContainer: live.store, zContainer: z.store, onDevice: device.store)
        let screen = try show(live, appearance: .ps3, containers: containers)
        defer { screen.close() }
        try await settle(screen)
        XCTAssertEqual(live.store.updateCount, 20)
        let labels = accessibilityNodes(in: screen.host.view).compactMap { $0.accessibilityLabel }
        XCTAssertTrue(labels.contains { $0.contains("Preview App 1") })
        XCTAssertFalse(labels.contains { $0 == "Connect Your Apps" || $0 == "Device App Tracking"
            || $0 == "On Device — TrollStore" || $0.contains("TrollStore edition") })
        let list = try nativeList(in: screen.host.view)
        let header = try XCTUnwrap(headerCell(containing: try segment(in: screen.host.view)))
        let headerFrame = header.convert(header.bounds, to: screen.window)
        let firstRow = try XCTUnwrap(list.visibleCells.filter { $0 !== header && $0.frame.height > 1 }
            .min(by: { $0.frame.minY < $1.frame.minY }))
        XCTAssertLessThanOrEqual(firstRow.convert(firstRow.bounds, to: screen.window).minY - headerFrame.maxY, 24)
        attach(screen, name: "All-Locations-installed-with-unavailable-device")
    }

    @MainActor func testUnavailableDeviceScanningDoesNotOfferManualTracking() async throws {
        let fixture = try await makeFixture(container: .onDevice, connected: false)
        await fixture.store.refresh(sources: fixture.catalog.sources)
        XCTAssertFalse(fixture.store.canAutomaticallyScanDevice)
        XCTAssertTrue(fixture.store.entries.isEmpty)
        XCTAssertEqual(fixture.store.updateCount, 0)
        XCTAssertNil(fixture.store.lastCheckedAt)
        let screen = try show(fixture, appearance: .dark, trackingSettings: true)
        defer { screen.close() }
        try await settle(screen)
        let nodes = accessibilityNodes(in: screen.host.view)
        XCTAssertTrue(nodes.contains {
            $0.accessibilityLabel?.contains("Unavailable") == true
                || $0.accessibilityValue?.contains("Unavailable") == true
        }, "Tracking must explain that automatic scanning is unavailable in this installation.")
        let labels = nodes.compactMap { $0.accessibilityLabel }
        XCTAssertFalse(labels.contains { $0.localizedCaseInsensitiveContains("manual") })
        for label in ["Track an Installed App", "Confirm Installed Version", "Edit Installed Version"] {
            XCTAssertNil(accessibilityElement(label: label, in: screen.host.view))
        }
        attach(screen, name: "TrollStore-automatic-scan-unavailable")
    }

    // MARK: - Fixtures and helpers

    @MainActor private func makeFixture(container: InstalledAppContainer = .liveContainer,
        connected: Bool = true, sourceName: String = "Preview Source") async throws -> UpdatesFixture {
        let suite = "ryp0-updates-scroll-layout-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.ps3.rawValue, forKey: "ryp0.native.appearance")
        defaults.set(AppAccent.purple.rawValue, forKey: "ryp0.native.accent")
        let source = RepositorySource(id: "updates-layout-fixture", name: sourceName,
            url: "ryp0-local://" + String(repeating: "e", count: 64), iconURL: nil, isBuiltIn: false)
        defaults.set(try JSONEncoder().encode(UpdatesFixtureSources(activeSourceID: source.id, sources: [source])),
                     forKey: "ryp0.native.repository-sources.v1")
        let apps: [[String: Any]] = (0..<20).map { index in
            ["name": "Preview App \(index + 1)", "bundleIdentifier": "org.example.updates-layout-\(index)",
             "developerName": "Independent Developer", "iconURL": "", "category": "Tools",
             "localizedDescription": "A synthetic app used only to verify native scrolling.",
             "versions": [["version": "2.0", "date": "2026-10-20", "releaseChannel": "release", "size": 100,
                            "downloadURL": "https://example.com/preview-\(index).ipa",
                            "localizedDescription": "Improved stability and updated the interface."]]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["name": "Preview Source", "identifier": "updates-layout", "apps": apps])
        let loader = UpdatesFixtureLoader(data: data)
        let catalog = CatalogStore(client: loader, defaults: defaults)
        await catalog.bootstrap()
        await catalog.refreshAndWait()
        let repository = try XCTUnwrap(catalog.repository)
        defaults.set(repository.apps.map { FavoritesStore.key(source: source.url, appID: $0.id) },
                     forKey: "ryp0.native.favorites.v1")
        let favorites = FavoritesStore(defaults: defaults)
        let installed = repository.apps.map { app in
            let url = URL(fileURLWithPath: "/fixture/Applications/\(app.bundleIdentifier).app", isDirectory: true)
            return InstalledApplication(id: url.path, name: app.name, bundleIdentifier: app.bundleIdentifier,
                version: "1.0", buildVersion: nil, bundleURL: url, iconURL: nil,
                locationName: container == .onDevice ? container.title : "Preview",
                trackingOrigin: container == .onDevice ? .trollStoreScan : .containerScan)
        }
        let roots = connected ? [LiveContainerScanRoot(url: URL(fileURLWithPath: "/fixture/Applications"), name: "Preview")] : []
        let store = InstalledAppsStore(container: container, client: loader, defaults: defaults, hostedRoots: roots,
            scan: { roots in LiveContainerScanResult(apps: installed, warnings: [], scannedLocations: roots.map(\.name)) },
            deviceAccess: { connected },
            deviceScan: { LiveContainerScanResult(apps: installed, warnings: [], scannedLocations: [container.title]) })
        if connected { await store.refresh(sources: [source]) }
        return UpdatesFixture(catalog: catalog, store: store, favorites: favorites, defaults: defaults)
    }

    @MainActor private func show(_ fixture: UpdatesFixture, appearance: AppAppearance,
        ps3Clock: ThemeMotionClock? = nil, tabIsActive: Bool = false,
        width: CGFloat = 393, trackingSettings: Bool = false,
        containers: InstalledAppContainersStore? = nil) throws -> UpdatesHostedScreen {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let content = TabView {
            Group {
                if trackingSettings {
                    NavigationStack { DeviceTrackingSettingsScreen(store: fixture.store) }
                } else if let containers {
                    UpdatesScreen(favorites: fixture.favorites, containers: containers)
                } else {
                    UpdatesScreen(installedApps: fixture.store, favorites: fixture.favorites)
                }
            }
            .tabItem { Label("Updates", systemImage: "clock.arrow.circlepath") }
        }
        .environmentObject(fixture.catalog)
        .environment(\.appVisualTheme, appearance.visualTheme)
        .environment(\.appTabIsActive, tabIsActive)
        .environment(\.scenePhase, tabIsActive ? .active : .inactive)
        .environment(\.themeMotionClock, ps3Clock)
        .environment(\.dynamicTypeSize, .large)
        .preferredColorScheme(appearance.colorScheme)
        .defaultAppStorage(fixture.defaults)
        let view = AnyView(content)
        let host = UIHostingController(rootView: view)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 852)
        host.view.frame = window.bounds
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        return UpdatesHostedScreen(host: host, window: window, previous: previous)
    }

    @MainActor private func settle(_ screen: UpdatesHostedScreen) async throws {
        screen.host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        screen.host.view.layoutIfNeeded()
    }

    @MainActor private func select(_ index: Int, in screen: UpdatesHostedScreen) async throws -> UISegmentedControl {
        let selector = try segment(in: screen.host.view)
        selector.selectedSegmentIndex = index
        selector.sendActions(for: .valueChanged)
        try await settle(screen)
        let current = try segment(in: screen.host.view)
        XCTAssertEqual(current.selectedSegmentIndex, index)
        return current
    }

    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor private func segment(in view: UIView) throws -> UISegmentedControl {
        let segments = descendants(view).compactMap { $0 as? UISegmentedControl }.filter { $0.window != nil }
        XCTAssertEqual(segments.count, 1)
        return try XCTUnwrap(segments.first)
    }

    @MainActor private func headerCell(containing view: UIView) -> UICollectionViewCell? {
        var ancestor: UIView? = view
        while let current = ancestor {
            if let cell = current as? UICollectionViewCell { return cell }
            ancestor = current.superview
        }
        return nil
    }

    /// Checking the selector's frame alone misses a grouped row shaving off
    /// the capsule's curved ends. Test its full contour against public UIKit
    /// clipping geometry, including any explicit vector mask on an ancestor.
    @MainActor private func assertCapsuleFitsClippingAncestors(_ selector: UISegmentedControl,
        file: StaticString = #filePath, line: UInt = #line) {
        let radius = selector.bounds.height / 2
        let tolerance: CGFloat = 0.5
        let contour = (0...36).flatMap { step -> [CGPoint] in
            let angle = CGFloat(step) / 36 * .pi
            let left = CGPoint(x: selector.bounds.minX + radius - sin(angle) * radius,
                               y: selector.bounds.minY + radius + cos(angle) * radius)
            let right = CGPoint(x: selector.bounds.maxX - radius + sin(angle) * radius,
                                y: selector.bounds.minY + radius + cos(angle) * radius)
            return [left, right]
        }
        var ancestor = selector.superview
        while let view = ancestor {
            let points = contour.map { selector.convert($0, to: view) }
            if view.clipsToBounds || view.layer.masksToBounds {
                var corners: UIRectCorner = []
                let masked = view.layer.maskedCorners
                if masked.contains(.layerMinXMinYCorner) { corners.insert(.topLeft) }
                if masked.contains(.layerMaxXMinYCorner) { corners.insert(.topRight) }
                if masked.contains(.layerMinXMaxYCorner) { corners.insert(.bottomLeft) }
                if masked.contains(.layerMaxXMaxYCorner) { corners.insert(.bottomRight) }
                let clip = UIBezierPath(roundedRect: view.bounds.insetBy(dx: -tolerance, dy: -tolerance),
                    byRoundingCorners: corners,
                    cornerRadii: CGSize(width: view.layer.cornerRadius, height: view.layer.cornerRadius))
                let outside = points.filter { !clip.contains($0) }
                XCTAssertTrue(outside.isEmpty,
                    "The complete selector capsule must fit inside \(type(of: view))'s clipping bounds. bounds=\(view.bounds), radius=\(view.layer.cornerRadius), selector=\(selector.bounds), outside=\(outside.prefix(3))",
                    file: file, line: line)
            }
            if let mask = view.layer.mask as? CAShapeLayer, let path = mask.path {
                let inverse = mask.affineTransform().inverted()
                let maskPoints = points.map { point -> CGPoint in
                    let translated = CGPoint(x: point.x - mask.position.x,
                                             y: point.y - mask.position.y).applying(inverse)
                    return CGPoint(x: translated.x + mask.bounds.minX + mask.anchorPoint.x * mask.bounds.width,
                                   y: translated.y + mask.bounds.minY + mask.anchorPoint.y * mask.bounds.height)
                }
                let rule: CGPathFillRule = mask.fillRule == .evenOdd ? .evenOdd : .winding
                // A small tolerance ignores antialiasing on mask boundaries.
                let edge = path.copy(strokingWithWidth: tolerance * 2, lineCap: .round,
                                     lineJoin: .round, miterLimit: 1)
                XCTAssertTrue(maskPoints.allSatisfy { path.contains($0, using: rule) || edge.contains($0) },
                    "The grouped row's vector mask must not crop either selector end.", file: file, line: line)
            }
            ancestor = view.superview
        }
    }

    @MainActor private func backgroundProbe(in screen: UpdatesHostedScreen) throws -> UIView {
        // This is the application's own ordinary UIKit layout probe, already
        // used by PS3 geometry regressions, not a private UIKit Canvas class.
        let probes = descendants(screen.host.view).filter {
            String(describing: type(of: $0)).contains("ThemeViewportProbeView") && $0.window === screen.window
        }
        XCTAssertEqual(probes.count, 1, "Exactly one PS3 canvas must exist even while content sections animate.")
        return try XCTUnwrap(probes.first)
    }

    @MainActor private func nativeList(in view: UIView) throws -> UICollectionView {
        let lists = descendants(view).compactMap { $0 as? UICollectionView }.filter { $0.window != nil && !$0.isHidden }
        XCTAssertEqual(lists.count, 1, "Exactly one native list must own the header and all rows.")
        return try XCTUnwrap(lists.first)
    }

    @MainActor private func refreshOwners(in view: UIView) -> [UIScrollView] {
        descendants(view).compactMap { $0 as? UIScrollView }.filter { $0.refreshControl != nil && $0.window != nil }
    }

    @MainActor private func navigation(in controller: UIViewController) throws -> UINavigationController {
        @MainActor func find(_ controller: UIViewController) -> UINavigationController? {
            if let navigation = controller as? UINavigationController { return navigation }
            return controller.children.lazy.compactMap { find($0) }.first
        }
        return try XCTUnwrap(find(controller))
    }

    @MainActor private func isDescendant(_ view: UIView, of ancestor: UIView) -> Bool {
        var current: UIView? = view
        while let node = current {
            if node === ancestor { return true }
            current = node.superview
        }
        return false
    }

    @MainActor private func contentRect(list: UIScrollView, navigation: UINavigationController, window: UIWindow) -> CGRect {
        let listFrame = list.convert(list.bounds, to: window)
        let top = max(listFrame.minY, navigation.navigationBar.convert(navigation.navigationBar.bounds, to: window).maxY)
        return CGRect(x: listFrame.minX, y: top, width: listFrame.width, height: max(0, listFrame.maxY - top))
    }

    @MainActor private func isVisibleInContent(_ view: UIView, list: UIScrollView,
        navigation: UINavigationController, window: UIWindow) -> Bool {
        guard view.window != nil else { return false }
        return view.convert(view.bounds, to: window).intersects(contentRect(list: list, navigation: navigation, window: window))
    }

    @MainActor private func isAccessibilityElementVisible(_ element: NSObject, list: UIScrollView,
        navigation: UINavigationController, window: UIWindow) -> Bool {
        if let view = element as? UIView {
            return isVisibleInContent(view, list: list, navigation: navigation, window: window)
        }
        guard !element.accessibilityFrame.isEmpty else { return false }
        return window.convert(element.accessibilityFrame, from: nil)
            .intersects(contentRect(list: list, navigation: navigation, window: window))
    }

    @MainActor private func accessibilityElement(identifier: String? = nil, label: String? = nil, in root: UIView) -> NSObject? {
        for candidate in accessibilityNodes(in: root) {
            let candidateIdentifier = (candidate as? UIAccessibilityIdentification)?.accessibilityIdentifier
            let candidateLabel = candidate.accessibilityLabel ?? (candidate as? UILabel)?.text
            if (identifier != nil && candidateIdentifier == identifier) || (label != nil && candidateLabel == label) {
                return candidate
            }
        }
        return nil
    }

    @MainActor private func containerElement(in root: UIView) -> NSObject? {
        accessibilityElement(identifier: "updates.container", in: root)
            ?? accessibilityNodes(in: root).first {
                $0.accessibilityLabel == "Installation Location" && ($0.accessibilityTraits.contains(.button)
                    || $0.accessibilityValue?.contains("updates available") == true)
            }
    }

    @MainActor private func accessibilityNodes(in root: NSObject) -> [NSObject] {
        // SwiftUI rows may expose several nested virtual containers rather
        // than UIViews. Walk only public UIKit container APIs, not private
        // implementation classes, selectors, reflection, or KVC.
        var nodes: [NSObject] = []
        var pending: [(NSObject, Int)] = [(root, 0)]
        var visited = Set<ObjectIdentifier>()
        while let (node, depth) = pending.popLast(), nodes.count < 5_000 {
            guard depth <= 64, visited.insert(ObjectIdentifier(node)).inserted else { continue }
            nodes.append(node)
            var children: [NSObject] = []
            if let view = node as? UIView { children.append(contentsOf: view.subviews) }
            if let bar = node as? UINavigationBar {
                children.append(contentsOf: (bar.topItem?.leftBarButtonItems ?? []) + (bar.topItem?.rightBarButtonItems ?? []))
            }
            children.append(contentsOf: (node.accessibilityElements ?? []).compactMap { $0 as? NSObject })
            children.append(contentsOf: (node.automationElements ?? []).compactMap { $0 as? NSObject })
            let count = node.accessibilityElementCount()
            if count > 0 && count < 1_000 {
                for index in 0..<count {
                    if let child = node.accessibilityElement(at: index) as? NSObject { children.append(child) }
                }
            }
            pending.append(contentsOf: children.reversed().map { ($0, depth + 1) })
        }
        return nodes
    }

    @MainActor private func attachAccessibilityTree(_ screen: UpdatesHostedScreen, name: String) {
        let lines = accessibilityNodes(in: screen.host.view).compactMap { node -> String? in
            let identifier = (node as? UIAccessibilityIdentification)?.accessibilityIdentifier ?? ""
            let label = node.accessibilityLabel ?? (node as? UILabel)?.text ?? ""
            guard !identifier.isEmpty || !label.isEmpty else { return nil }
            return "\(type(of: node)) id=\(identifier) label=\(label) frame=\(node.accessibilityFrame)"
        }
        let attachment = XCTAttachment(string: lines.prefix(300).joined(separator: "\n"))
        attachment.name = "Updates public accessibility tree - \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func attach(_ screen: UpdatesHostedScreen, name: String) {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: screen.host.view.bounds.size, format: format).image { _ in
            XCTAssertTrue(screen.host.view.drawHierarchy(in: screen.host.view.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Updates native scrolling - \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let png = image.pngData() { try? png.write(to: URL(fileURLWithPath: "/tmp/ryp0-updates-native-\(name).png")) }
    }
}

// MARK: - Updates Fixture Sources

private struct UpdatesFixtureSources: Encodable {
    let activeSourceID: String
    let sources: [RepositorySource]
}

// MARK: - Updates Fixture

@MainActor private struct UpdatesFixture {
    let catalog: CatalogStore
    let store: InstalledAppsStore
    let favorites: FavoritesStore
    let defaults: UserDefaults
}

// MARK: - Updates Hosted Screen

@MainActor private struct UpdatesHostedScreen {
    let host: UIHostingController<AnyView>
    let window: UIWindow
    let previous: UIWindow?

    func close() { window.isHidden = true; previous?.makeKeyAndVisible() }
}

// MARK: - Updates Fixture Loader

private actor UpdatesFixtureLoader: CatalogLoading {
    let data: Data

    init(data: Data) { self.data = data }

    private func snapshot() throws -> CatalogSnapshot {
        CatalogSnapshot(repository: try JSONDecoder().decode(Repository.self, from: data), data: data)
    }

    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? { try? snapshot() }
    func fetchSnapshot(for source: RepositorySource) throws -> CatalogSnapshot { try snapshot() }
    func fetchCatalog(for source: RepositorySource) throws -> Repository { try snapshot().repository }
    func storeCommittedCatalog(_ data: Data, for source: RepositorySource) {}
    func clearCache() {}
    func importLocalCatalog(_ data: Data) throws -> LocalCatalogImport { throw RepositoryError.invalidCatalog }
    func localCatalogData(for source: RepositorySource) -> Data { data }
    func removeLocalCatalog(for source: RepositorySource) {}
}
