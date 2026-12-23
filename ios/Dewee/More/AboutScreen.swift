import SwiftUI

/// The app's version, its licence and what it is made of.
struct AboutScreen: View {
    private static let license = URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!
    private static let source = URL(string: "https://github.com/nextlevelbuilder/dewee-mobile-app")!

    var body: some View {
        ScreenList {
            Section {
                LabeledContent("App version", value: SupportView.appVersion)
            }
            Section {
                Text("Dewee for iOS is open source under the Apache License 2.0. It is provided as is, without warranties of any kind.")
                    .fixedSize(horizontal: false, vertical: true)
                Link("Read the licence", destination: Self.license).frame(minHeight: 44)
                Link("Source code", destination: Self.source).frame(minHeight: 44)
            } header: {
                Text("Licence")
            } footer: {
                Text("This app contains no third-party packages or fonts.").footerNote()
            }
        }
        .navigationTitle("About Dewee")
        .navigationBarTitleDisplayMode(.inline)
    }
}
