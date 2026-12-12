import SwiftUI
import PiksCore

@main
struct PiksApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var container: AppContainer
    @State private var viewModel: PiksViewModel

    init() {
        let c = AppContainer()
        c.backupCoordinator.registerBackgroundTasks()
        let vm = PiksViewModel(container: c)
        _container = State(initialValue: c)
        _viewModel = State(initialValue: vm)
    }

    var body: some Scene {
        WindowGroup {
            PiksRootView(vm: viewModel)
                .task {
                    await viewModel.boot()
                }
                .onOpenURL { url in
                    viewModel.handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        viewModel.onAppForegrounded()
                    case .background:
                        viewModel.onAppBackgrounded()
                    default:
                        break
                    }
                }
        }
    }
}

private struct PiksRootView: View {
    @Environment(\.colorScheme) private var systemScheme
    @Bindable var vm: PiksViewModel

    private var effectiveDark: Bool {
        switch vm.settings.themeMode {
        case .system: return systemScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    private var preferredScheme: ColorScheme? {
        switch vm.settings.themeMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var colorTokens: PiksColorTokens {
        PiksColorTokens.resolved(isDark: effectiveDark, accentHex: vm.settings.accentColorHex)
    }

    var body: some View {
        ZStack {
            if vm.booting {
                bootView
            } else if vm.user == nil {
                AuthScreen(vm: vm)
            } else if vm.showInitialSetupWizard {
                InitialSetupWizardScreen(vm: vm)
            } else {
                PiksAppShell(vm: vm, showBottomBar: true) {
                    activeSectionView
                }
            }

            // Full-screen Lightbox overlay
            if let lbIndex = vm.lightboxIndex {
                let sourceItems = vm.customLightboxItems ?? vm.items
                if !sourceItems.isEmpty {
                    LightboxScreen(vm: vm, items: sourceItems, initialIndex: lbIndex)
                        .transition(.opacity)
                        .zIndex(50)
                }
            }

            // Global 5-second Undo Toast Banner
            if let toast = vm.activeToast {
                VStack {
                    Spacer()
                    PiksToastBanner(toast: toast) {
                        if vm.activeToast?.id == toast.id {
                            vm.activeToast = nil
                        }
                    }
                    .padding(.bottom, vm.selectedIds.isEmpty ? 68 : 138)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(80)
            }

            // App Lock Overlay (highest z-index)
            if vm.isAppLocked && vm.user != nil {
                AppLockScreen(vm: vm)
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .environment(\.piksColors, colorTokens)
        .preferredColorScheme(preferredScheme)
        .tint(colorTokens.accent)
        .animation(.easeInOut(duration: 0.2), value: vm.lightboxIndex != nil)
        .animation(.easeInOut(duration: 0.2), value: vm.activeToast?.id)
        .animation(.easeInOut(duration: 0.2), value: vm.isAppLocked)
        .sheet(isPresented: $vm.showUploadSheet) {
            UploadQueueSheet(vm: vm)
                .environment(\.piksColors, colorTokens)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(isPresented: $vm.showVaultSetup) {
            VaultSetupSheet(vm: vm)
                .environment(\.piksColors, colorTokens)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(isPresented: $vm.showVaultUnlock) {
            VaultUnlockSheet(vm: vm)
                .environment(\.piksColors, colorTokens)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(isPresented: $vm.showRotatePassphrase) {
            VaultRotatePassphraseSheet(vm: vm)
                .environment(\.piksColors, colorTokens)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(item: $vm.passwordPrompt) { req in
            PasswordConfirmSheet(vm: vm, request: req)
                .environment(\.piksColors, colorTokens)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(item: $vm.editingMedia) { media in
            PhotoEditorScreen(vm: vm, item: media)
                .environment(\.piksColors, colorTokens)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(item: $vm.shareAlbumTarget) { album in
            ShareAlbumSheet(vm: vm, album: album)
                .environment(\.piksColors, colorTokens)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(isPresented: Binding(
            get: { vm.albumPickerTargetIds != nil },
            set: { if !$0 { vm.albumPickerTargetIds = nil } }
        )) {
            if let ids = vm.albumPickerTargetIds {
                AlbumPickerSheet(vm: vm, mediaIds: ids)
                    .environment(\.piksColors, colorTokens)
                    .preferredColorScheme(preferredScheme)
            }
        }
        .sheet(isPresented: Binding(
            get: { vm.sharingActivityURLs != nil },
            set: { if !$0 { vm.sharingActivityURLs = nil } }
        )) {
            if let urls = vm.sharingActivityURLs {
                ShareActivitySheet(items: urls) {
                    vm.sharingActivityURLs = nil
                }
            }
        }
    }

    @ViewBuilder
    private var activeSectionView: some View {
        switch vm.section {
        case .photos, .favorites, .trash:
            GalleryScreen(vm: vm)
        case .albums:
            AlbumsScreen(vm: vm)
        case .places:
            PlacesScreen(vm: vm)
        case .backup:
            BackupSettingsScreen(vm: vm)
        case .settings:
            SettingsScreen(vm: vm)
        case .admin:
            AdminScreen(vm: vm)
        }
    }

    private var bootView: some View {
        VStack(spacing: 14) {
            PiksShutterLogo(size: 58, animating: true)
            Text("Piks")
                .font(.piks(28, weight: .bold))
                .foregroundStyle(colorTokens.ink)
            ProgressView()
                .tint(colorTokens.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorTokens.canvas.ignoresSafeArea())
    }
}

