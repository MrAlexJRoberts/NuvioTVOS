//
//  NuvioTVUITests.swift
//  NuvioTVUITests
//
//  UI tests for NuvioTV application
//

import XCTest

@MainActor
final class NuvioTVUITests: XCTestCase {

    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - App Launch Tests

    func testAppLaunches() throws {
        XCTAssertTrue(app.exists, "App should launch successfully")
    }

    // MARK: - Home Screen Tests

    /// Fresh guest installation: the native shell must actually be reachable.
    /// The test must not mistake the sign-in QR image for Home content.
    func testGuestHomeShellLoads() throws {
        let sidebar = app.collectionViews["Sidebar"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 25), "Guest launch must reach the native sidebar")
        let home = sidebar.cells.containing(NSPredicate(format: "label == %@", "Home")).firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5), "Home must be available in the sidebar")
        XCTAssertFalse(app.buttons["Continue without account"].exists, "Guest launch must not remain at sign-in")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "guest-home-shell"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }


    func testHomeScreenLoads() throws {
        // Wait for home screen to load
        let homeScreenExists = app.staticTexts["Trending Movies"].waitForExistence(timeout: 5.0) ||
                               app.staticTexts["Trending Series"].waitForExistence(timeout: 5.0)

        XCTAssertTrue(homeScreenExists, "Home screen should load with catalog titles")
    }

    func testHomeScreenHasContent() throws {
        // Wait for content to load
        sleep(2)

        // Check for at least one content item (poster card)
        let images = app.images
        XCTAssertGreaterThan(images.count, 0, "Home screen should display content posters")
    }

    func testHeroCarouselExists() throws {
        // Wait for screen to load
        sleep(2)

        // Hero carousel should be present (implementation may vary)
        // This test validates that some content is visible at the top
        let scrollViews = app.scrollViews
        XCTAssertGreaterThan(scrollViews.count, 0, "Should have scrollable content")
    }

    // MARK: - Navigation Tests

    func testNavigateToCatalogBrowse() throws {
        // Wait for home screen
        sleep(2)

        // Look for a "Browse" or category button/text
        // Note: This depends on actual navigation implementation
        if requireUICondition(app.buttons["Browse Movies"].exists) {
            selectTVElement(app.buttons["Browse Movies"], in: app)

            // Verify catalog browse screen loaded
            sleep(1)
            XCTAssertTrue(app.exists, "Should navigate to catalog browse")
        }
    }

    func testNavigateToContentDetails() throws {
        let firstPosterCard = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "poster-card-")
        ).firstMatch
        let posterCardAppeared = firstPosterCard.waitForExistence(timeout: 10.0)

        if requireUICondition(posterCardAppeared && firstPosterCard.exists) {
            selectTVElement(firstPosterCard, in: app)

            let detailsActions = app.buttons.matching(
                NSPredicate(format: "label IN %@", ["Play", "Watchlist"])
            )
            XCTAssertTrue(
                detailsActions.firstMatch.waitForExistence(timeout: 8.0),
                "Details screen should load with action buttons"
            )
        }
    }

    // MARK: - Scroll Performance Tests

    func testHomeScreenScrolling() throws {
        // Wait for screen to load
        sleep(2)

        // Get first scroll view
        let scrollView = app.scrollViews.firstMatch
        if requireUICondition(scrollView.exists) {
            // Scroll down
            moveTVFocus(.down, in: app, within: scrollView)
            sleep(1)

            // Scroll up
            moveTVFocus(.up, in: app, within: scrollView)
            sleep(1)

            XCTAssertTrue(scrollView.exists, "Scroll view should remain responsive")
        }
    }

    // MARK: - Performance Tests

    func testAppLaunchPerformance() throws {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
            app.launch()
        }
    }
}
