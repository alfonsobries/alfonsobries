import AuthenticationServices
import SwiftUI

struct RootView: View {
    @Environment(Session.self) private var session
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router

        if let api = session.api, let realtime = session.realtime, let person = session.person {
            MainTabs(api: api, realtime: realtime, person: person)
            .tabBarMinimizeBehavior(.onScrollDown)
            .id(person.id)
            .sheet(isPresented: $router.isShowingSettings) { SettingsScreen(api: api, person: person) }
            .sheet(item: Binding { router.unlockRequestID.map(UnlockSheetID.init) } set: { router.unlockRequestID = $0?.id }) { item in
                UnlockAnswerSheet(api: api, id: item.id)
            }
            .sheet(item: Binding { router.deviceCode.map(DeviceSheetID.init) } set: { router.deviceCode = $0?.id }) { item in
                DeviceLinkSheet(api: api, code: item.id)
            }
            .onAppear { realtime.start() }
        } else if session.api != nil {
            ProgressView().task { await session.refreshPerson() }
        } else {
            SignInView()
        }
    }
}

private struct SignInView: View {
    @Environment(Session.self) private var session
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(.logo).resizable().scaledToFit().frame(width: 112, height: 112).clipShape(.rect(cornerRadius: 26, style: .continuous)).shadow(color: .black.opacity(0.15), radius: 18, y: 8)
            Text("Hola").font(.largeTitle.weight(.bold))
            Text("La app de la casa.").font(.title3).foregroundStyle(.secondary)
            Spacer()
            if let error = session.signInError { Text(error).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center) }
            SignInWithAppleButton(.signIn) { $0.requestedScopes = [.fullName, .email] } onCompletion: { result in Task { await session.signIn(with: result) } }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black).id(scheme)
                .frame(height: 54).clipShape(.capsule).disabled(session.isSigningIn).overlay { if session.isSigningIn { ProgressView() } }
        }
        .padding(28)
    }
}

private struct DeviceSheetID: Identifiable {
    let id: String
}

private struct UnlockSheetID: Identifiable {
    let id: Int
}

private struct MainTabs: View {
    let api: API
    let realtime: Realtime
    let person: Person
    private let cache: DiskCache
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var phase
    @State private var wallet: WalletStore

    init(api: API, realtime: Realtime, person: Person) {
        self.api = api
        self.realtime = realtime
        self.person = person
        cache = DiskCache(name: "apps-\(person.id)")
        _wallet = State(initialValue: WalletStore(api: api, realtime: realtime, cache: cache, me: person.member))
    }

    var body: some View {
        @Bindable var router = router

        TabView(selection: $router.tab) {
            Tab("Chat", systemImage: "bubble.left.fill", value: .chat) { ChatScreen(api: api, realtime: realtime, person: person) }
            Tab("Apps", systemImage: "square.grid.2x2.fill", value: .apps) { AppsScreen(api: api, realtime: realtime, person: person, cache: cache, wallet: wallet) }
        }
        // The documents have to be on the phone before the connection is gone,
        // whichever tab the app opens on.
        .task { await wallet.refresh() }
        .onAppear {
            router.openShieldDraft()
            Blocking.shareWithWidgets()
        }
        .onChange(of: phase) { _, phase in
            guard phase == .active else { return }
            router.openShieldDraft()
            Task { await wallet.refresh() }
        }
    }
}
