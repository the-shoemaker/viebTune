#if STORE
import SwiftUI

/// The App Store's version has no requests: these take the place of everything that would show them.
@MainActor final class Lidarr {
    static let shared = Lidarr()
    let isOn = false
}
struct ActivityBell: View { var body: some View { EmptyView() } }
struct RequestsPage: View { var body: some View { EmptyView() } }
struct RequestSettings: View { var body: some View { EmptyView() } }
struct RequestShelf: View { let text: String; var alone = false; var body: some View { EmptyView() } }
#endif
