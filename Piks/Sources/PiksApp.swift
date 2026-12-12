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
    @State private var minSplashDone = false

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
            if vm.booting || !minSplashDone {
                bootView
                    .transition(.opacity)
            } else if vm.user == nil {
                AuthScreen(vm: vm)
                    .transition(.opacity)
            } else if vm.showInitialSetupWizard {
                InitialSetupWizardScreen(vm: vm)
                    .transition(.opacity)
            } else {
                PiksAppShell(vm: vm, showBottomBar: true) {
                    ZStack {
                        activeSectionView
                            .id(navTransitionKey)
                            .transition(.piksSectionSlide(
                                direction: vm.navTransitionDirection,
                                isSubPage: vm.navTransitionIsSubPage
                            ))
                    }
                    .animation(.easeInOut(duration: 0.21), value: navTransitionKey)
                }
            }

            // Full-screen Lightbox overlay with Android-matching scale 0.94 -> 1.0 + fade enter/exit
            if let lbIndex = vm.lightboxIndex {
                let sourceItems = vm.customLightboxItems ?? vm.items
                if !sourceItems.isEmpty {
                    LightboxScreen(vm: vm, items: sourceItems, initialIndex: lbIndex)
                        .transition(
                            .asymmetric(
                                insertion: .scale(scale: 0.94).combined(with: .opacity),
                                removal: .scale(scale: 0.95).combined(with: .opacity)
                            )
                        )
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

            // Vault Unlock centered modal overlay (above Gallery, Drawer, and Lightbox)
            if vm.showVaultUnlockOverlay {
                VaultUnlockSheet(vm: vm)
                    .transition(.opacity)
                    .zIndex(90)
            }

            // App Lock Overlay (highest z-index)
            if !vm.booting && minSplashDone && vm.isAppLocked && vm.user != nil {
                AppLockScreen(vm: vm)
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .environment(\.piksColors, colorTokens)
        .preferredColorScheme(preferredScheme)
        .tint(colorTokens.accent)
        .animation(.easeInOut(duration: 0.25), value: vm.booting || !minSplashDone)
        .animation(.easeInOut(duration: 0.2), value: vm.lightboxIndex != nil)
        .animation(.easeInOut(duration: 0.2), value: vm.activeToast?.id)
        .animation(.easeInOut(duration: 0.18), value: vm.showVaultUnlockOverlay)
        .animation(.easeInOut(duration: 0.2), value: vm.isAppLocked)
        .task {
            // Give the 1.35s 3-stage logo morph animation a full clean moment to play (matching Android)
            try? await Task.sleep(nanoseconds: 1_550_000_000)
            minSplashDone = true
        }
        .sheet(item: $vm.activeSheet, onDismiss: { vm.flushPendingSheetAfterDismiss() }) { sheet in
            let isDarkStudioSheet: Bool = {
                if case .photoEditor = sheet { return true }
                return false
            }()
            Group {
                switch sheet {
                case .upload:
                    UploadQueueSheet(vm: vm)
                case .vaultSetup:
                    VaultSetupSheet(vm: vm)
                case .vaultUnlock:
                    VaultUnlockSheet(vm: vm)
                case .rotatePassphrase:
                    VaultRotatePassphraseSheet(vm: vm)
                case .passwordConfirm(let req):
                    PasswordConfirmSheet(vm: vm, request: req)
                case .photoEditor(let media):
                    PhotoEditorScreen(vm: vm, item: media)
                case .shareAlbum(let album):
                    ShareAlbumSheet(vm: vm, album: album)
                case .albumPicker(let ids):
                    AlbumPickerSheet(vm: vm, mediaIds: ids)
                case .shareActivity(let urls):
                    ShareActivitySheet(items: urls) {
                        vm.activeSheet = nil
                    }
                }
            }
            .environment(\.piksColors, colorTokens)
            .preferredColorScheme(isDarkStudioSheet ? .dark : preferredScheme)
        }
    }

    private var navTransitionKey: String {
        "\(vm.section.rawValue)_\(vm.selectedAlbumId ?? "")"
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

    /// Exact 1:1 Android splash screen: 3-stage morphing logo + "piks." + "Private. Fast. Simple." (no spinner)
    private var bootView: some View {
        VStack(spacing: 0) {
            AnimatedPiksLogo(size: 84, continuousPulse: true)
            Spacer().frame(height: 20)
            Text("piks.")
                .font(.piks(36, weight: .bold))
                .tracking(-0.8)
                .foregroundStyle(colorTokens.ink)
            Spacer().frame(height: 6)
            Text("Private. Fast. Simple.")
                .font(.piks(13.5, weight: .medium))
                .tracking(0.4)
                .foregroundStyle(colorTokens.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorTokens.canvas.ignoresSafeArea())
    }
}

private struct PiksSlideFadeModifier: ViewModifier {
    let offsetX: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .offset(x: offsetX)
            .opacity(opacity)
    }
}

private extension AnyTransition {
    static func piksSectionSlide(direction: Int, isSubPage: Bool) -> AnyTransition {
        let dir = CGFloat(direction >= 0 ? 1 : -1)
        let inOffset = dir * (isSubPage ? 56 : 26)
        let outOffset = -dir * (isSubPage ? 34 : 20)
        return .asymmetric(
            insertion: .modifier(
                active: PiksSlideFadeModifier(offsetX: inOffset, opacity: 0),
                identity: PiksSlideFadeModifier(offsetX: 0, opacity: 1)
            ),
            removal: .modifier(
                active: PiksSlideFadeModifier(offsetX: outOffset, opacity: 0),
                identity: PiksSlideFadeModifier(offsetX: 0, opacity: 1)
            )
        )
    }
}

