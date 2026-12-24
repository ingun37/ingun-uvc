//
//  VidUploadingApp.swift
//  VidUploading
//
//  Created by Ingun Jon on 12/22/26.
//

import SwiftUI

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct VidUploadingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        Window("VidUploading", id: "uploader") {
            ContentView()
        }
    }
}
