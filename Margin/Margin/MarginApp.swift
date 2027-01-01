//
//  MarginApp.swift
//  Margin
//
//  Created by Eddie Pietschmann on 30.11.26.
//

import SwiftUI

@main
struct MarginApp: App {
    static let browserWindowID = "browser"

    /// Shared by all windows: rule lists are compiled once per launch.
    @State private var contentBlocker = ContentBlocker()
    /// Arti runs on demand, when the first Tor tab is opened.
    @State private var torService: any TorService = ArtiTorService()
    /// Shared by all windows, so downloads survive closing the window that started them.
    @State private var downloadManager = DownloadManager()

    var body: some Scene {
        WindowGroup(id: Self.browserWindowID) {
            BrowserView(contentBlocker: contentBlocker, torService: torService, downloadManager: downloadManager)
                .frame(minWidth: 760, minHeight: 480)
                .task { await contentBlocker.prepare() }
                .onAppear { AppearanceMode.startFollowingSetting() }
                // System controls (switches, prominent buttons, pickers) take Pilcr orange.
                .tint(Theme.accent)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 860)
        .commands { BrowserCommands() }
    }
}
