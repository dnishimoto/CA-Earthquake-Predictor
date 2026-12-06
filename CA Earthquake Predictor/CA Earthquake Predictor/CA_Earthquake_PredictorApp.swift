//
//  CA_Earthquake_PredictorApp.swift
//  CA Earthquake Predictor
//
//  Created by David Nishimoto on 12/4/26.
//

import SwiftUI
import CoreData

@main
struct CA_Earthquake_PredictorApp: App {
    let persistenceController = PersistenceController.shared

    var body: some Scene {
        WindowGroup {
            // NavigationStack provides the navigation bar that hosts ContentView's toolbar items.
            NavigationStack {
                ContentView()
                    .environment(\.managedObjectContext, persistenceController.container.viewContext)
            }
        }
    }
}
