//
//  repIQApp.swift
//  repIQ
//
//  Created by Alfonso Magallon on 3/2/26.
//

import SwiftUI
import Supabase

@main
struct repIQApp: App {
    init() {
        // Transparent bars so the screen gradient runs behind them; titles in
        // Outfit like everything else.
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithTransparentBackground()
        navAppearance.titleTextAttributes = [
            .foregroundColor: UIColor(RQColors.textPrimary),
            .font: UIFont(name: RQFont.Weight.medium.rawValue, size: 17) ?? .systemFont(ofSize: 17, weight: .medium)
        ]
        navAppearance.largeTitleTextAttributes = [
            .foregroundColor: UIColor(RQColors.textPrimary),
            .font: UIFont(name: RQFont.Weight.medium.rawValue, size: 30) ?? .systemFont(ofSize: 30, weight: .medium)
        ]
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance
        UINavigationBar.appearance().tintColor = UIColor(RQColors.textPrimary)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    // Handle Supabase auth callback (email confirmation, OAuth)
                    Task { _ = try? await supabase.auth.session(from: url) }
                }
        }
    }
}
