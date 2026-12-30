import Foundation

// MARK: - User & Auth

public struct UserProfile: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String
    public let email: String?
    public let role: String // "admin" | "user"
    public let quotaBytes: Int64
    public let usedBytes: Int64
    public let photoBytes: Int64
    public let videoBytes: Int64
    public let serverVersion: String?
    public let encryptByDefault: Bool
    public let autoLockMinutes: Int
    public let themePreference: String
    public let accentColor: String
    public let gridDensity: String
    public let albumGridColumns: Int
    public let gridAspect: String
    public let gridSpacing: String
    public let roundedGridCorners: Bool
    public let mapTheme: String
    public let hasAvatar: Bool
    public let avatarUpdatedAt: String?
    public let hasVault: Bool
    public let authKeyVersion: Int
    public let authKdfSaltB64: String?
    public let hasPassword: Bool
    public let requireEncryption: Bool
    public let isDisabled: Bool
    public let hideFromShareSearch: Bool
    public let setupWizardCompleted: Bool?
    public let subscriptionTier: String
    public let adminGrantedQuotaBytes: Int64?
    public let createdAt: String
    public let trashCount: Int
    public let trashSizeBytes: Int64
    public let trashRetentionDays: Int

    public var isAdmin: Bool { role == "admin" }

    public init(
        id: String,
        username: String,
        displayName: String,
        email: String? = nil,
        role: String,
        quotaBytes: Int64 = 0,
        usedBytes: Int64 = 0,
        photoBytes: Int64 = 0,
        videoBytes: Int64 = 0,
        serverVersion: String? = nil,
        encryptByDefault: Bool = false,
        autoLockMinutes: Int = 30,
        themePreference: String = "system",
        accentColor: String = "#448AFF",
        gridDensity: String = "condensed",
        albumGridColumns: Int = 3,
        gridAspect: String = "square",
        gridSpacing: String = "normal",
        roundedGridCorners: Bool = true,
        mapTheme: String = "system",
        hasAvatar: Bool = false,
        avatarUpdatedAt: String? = nil,
        hasVault: Bool = false,
        authKeyVersion: Int = 0,
        authKdfSaltB64: String? = nil,
        hasPassword: Bool = true,
        requireEncryption: Bool = true,
        isDisabled: Bool = false,
        hideFromShareSearch: Bool = false,
        setupWizardCompleted: Bool? = nil,
        subscriptionTier: String = "free",
        adminGrantedQuotaBytes: Int64? = nil,
        createdAt: String = "",
        trashCount: Int = 0,
        trashSizeBytes: Int64 = 0,
        trashRetentionDays: Int = 30
    ) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.email = email
        self.role = role
        self.quotaBytes = quotaBytes
        self.usedBytes = usedBytes
        self.photoBytes = photoBytes
        self.videoBytes = videoBytes
        self.serverVersion = serverVersion
        self.encryptByDefault = encryptByDefault
        self.autoLockMinutes = autoLockMinutes
        self.themePreference = themePreference
        self.accentColor = accentColor
        self.gridDensity = gridDensity
        self.albumGridColumns = albumGridColumns
        self.gridAspect = gridAspect
        self.gridSpacing = gridSpacing
        self.roundedGridCorners = roundedGridCorners
        self.mapTheme = mapTheme
        self.hasAvatar = hasAvatar
        self.avatarUpdatedAt = avatarUpdatedAt
        self.hasVault = hasVault
        self.authKeyVersion = authKeyVersion
        self.authKdfSaltB64 = authKdfSaltB64
        self.hasPassword = hasPassword
        self.requireEncryption = requireEncryption
        self.isDisabled = isDisabled
        self.hideFromShareSearch = hideFromShareSearch
        self.setupWizardCompleted = setupWizardCompleted
        self.subscriptionTier = subscriptionTier
        self.adminGrantedQuotaBytes = adminGrantedQuotaBytes
        self.createdAt = createdAt
        self.trashCount = trashCount
        self.trashSizeBytes = trashSizeBytes
        self.trashRetentionDays = trashRetentionDays
    }

    enum CodingKeys: String, CodingKey {
        case id, username, displayName, email, role, quotaBytes, usedBytes, photoBytes, videoBytes, serverVersion, encryptByDefault
        case autoLockMinutes, themePreference, accentColor, gridDensity, albumGridColumns, gridAspect
        case gridSpacing, roundedGridCorners, mapTheme, hasAvatar, avatarUpdatedAt
        case hasVault, authKeyVersion, authKdfSaltB64, hasPassword, requireEncryption
        case isDisabled, hideFromShareSearch, setupWizardCompleted, subscriptionTier, adminGrantedQuotaBytes, createdAt
        case trashCount, trashSizeBytes, trashRetentionDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? username
        email = try c.decodeIfPresent(String.self, forKey: .email)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "user"
        quotaBytes = try c.decodeIfPresent(Int64.self, forKey: .quotaBytes) ?? 0
        usedBytes = try c.decodeIfPresent(Int64.self, forKey: .usedBytes) ?? 0
        photoBytes = try c.decodeIfPresent(Int64.self, forKey: .photoBytes) ?? 0
        videoBytes = try c.decodeIfPresent(Int64.self, forKey: .videoBytes) ?? 0
        serverVersion = try c.decodeIfPresent(String.self, forKey: .serverVersion)
        encryptByDefault = try c.decodeIfPresent(Bool.self, forKey: .encryptByDefault) ?? false
        autoLockMinutes = try c.decodeIfPresent(Int.self, forKey: .autoLockMinutes) ?? 30
        themePreference = try c.decodeIfPresent(String.self, forKey: .themePreference) ?? "system"
        accentColor = try c.decodeIfPresent(String.self, forKey: .accentColor) ?? "#448AFF"
        gridDensity = try c.decodeIfPresent(String.self, forKey: .gridDensity) ?? "condensed"
        let rawAlbumCols = try c.decodeIfPresent(Int.self, forKey: .albumGridColumns) ?? 3
        albumGridColumns = min(4, max(1, rawAlbumCols))
        gridAspect = try c.decodeIfPresent(String.self, forKey: .gridAspect) ?? "square"
        gridSpacing = try c.decodeIfPresent(String.self, forKey: .gridSpacing) ?? "normal"
        roundedGridCorners = try c.decodeIfPresent(Bool.self, forKey: .roundedGridCorners) ?? true
        mapTheme = try c.decodeIfPresent(String.self, forKey: .mapTheme) ?? "system"
        hasAvatar = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        avatarUpdatedAt = try c.decodeIfPresent(String.self, forKey: .avatarUpdatedAt)
        hasVault = try c.decodeIfPresent(Bool.self, forKey: .hasVault) ?? false
        authKeyVersion = try c.decodeIfPresent(Int.self, forKey: .authKeyVersion) ?? 0
        authKdfSaltB64 = try c.decodeIfPresent(String.self, forKey: .authKdfSaltB64)
        hasPassword = try c.decodeIfPresent(Bool.self, forKey: .hasPassword) ?? true
        requireEncryption = try c.decodeIfPresent(Bool.self, forKey: .requireEncryption) ?? true
        isDisabled = try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
        hideFromShareSearch = try c.decodeIfPresent(Bool.self, forKey: .hideFromShareSearch) ?? false
        setupWizardCompleted = try c.decodeIfPresent(Bool.self, forKey: .setupWizardCompleted)
        subscriptionTier = try c.decodeIfPresent(String.self, forKey: .subscriptionTier) ?? "free"
        adminGrantedQuotaBytes = try c.decodeIfPresent(Int64.self, forKey: .adminGrantedQuotaBytes)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        trashCount = try c.decodeIfPresent(Int.self, forKey: .trashCount) ?? 0
        trashSizeBytes = try c.decodeIfPresent(Int64.self, forKey: .trashSizeBytes) ?? 0
        trashRetentionDays = try c.decodeIfPresent(Int.self, forKey: .trashRetentionDays) ?? 30
    }
}

// MARK: - Vault

public struct ExactDuplicateGroupDto: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let reason: String
    public let similarity: Double
    public let items: [MediaItem]

    public init(id: String, reason: String = "exact", similarity: Double = 1.0, items: [MediaItem] = []) {
        self.id = id
        self.reason = reason
        self.similarity = similarity
        self.items = items
    }
}

public struct DuplicatesResponse: Codable, Equatable, Sendable {
    public let groups: [ExactDuplicateGroupDto]

    public init(groups: [ExactDuplicateGroupDto] = []) {
        self.groups = groups
    }
}

public struct VaultKdfParams: Codable, Equatable, Sendable {
    public let algorithm: String
    public let timeCost: Int
    public let memoryKiB: Int
    public let parallelism: Int

    public init(
        algorithm: String = "argon2id",
        timeCost: Int = 3,
        memoryKiB: Int = 32768,
        parallelism: Int = 1
    ) {
        self.algorithm = algorithm
        self.timeCost = timeCost
        self.memoryKiB = memoryKiB
        self.parallelism = parallelism
    }

    enum CodingKeys: String, CodingKey { case algorithm, timeCost, memoryKiB, parallelism }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        algorithm = try c.decodeIfPresent(String.self, forKey: .algorithm) ?? "argon2id"
        timeCost = try c.decodeIfPresent(Int.self, forKey: .timeCost) ?? 3
        memoryKiB = try c.decodeIfPresent(Int.self, forKey: .memoryKiB) ?? 32768
        parallelism = try c.decodeIfPresent(Int.self, forKey: .parallelism) ?? 1
    }
}

public struct VaultKeyBundle: Codable, Equatable, Sendable {
    public let keyVersion: Int
    public let kdfParams: VaultKdfParams
    public let kdfSaltB64: String
    public let wrappedMasterKeyB64: String
    public let wrapIvB64: String
    public let recoveryWrappedMkB64: String?
    public let recoveryWrapIvB64: String?
    public let sharePublicKeyB64: String?
    public let wrappedSharePrivateKeyB64: String?
    public let sharePrivateKeyIvB64: String?
    public let updatedAt: String

    public init(
        keyVersion: Int,
        kdfParams: VaultKdfParams,
        kdfSaltB64: String,
        wrappedMasterKeyB64: String,
        wrapIvB64: String,
        recoveryWrappedMkB64: String? = nil,
        recoveryWrapIvB64: String? = nil,
        sharePublicKeyB64: String? = nil,
        wrappedSharePrivateKeyB64: String? = nil,
        sharePrivateKeyIvB64: String? = nil,
        updatedAt: String = ""
    ) {
        self.keyVersion = keyVersion
        self.kdfParams = kdfParams
        self.kdfSaltB64 = kdfSaltB64
        self.wrappedMasterKeyB64 = wrappedMasterKeyB64
        self.wrapIvB64 = wrapIvB64
        self.recoveryWrappedMkB64 = recoveryWrappedMkB64
        self.recoveryWrapIvB64 = recoveryWrapIvB64
        self.sharePublicKeyB64 = sharePublicKeyB64
        self.wrappedSharePrivateKeyB64 = wrappedSharePrivateKeyB64
        self.sharePrivateKeyIvB64 = sharePrivateKeyIvB64
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case keyVersion, kdfParams, kdfSaltB64, wrappedMasterKeyB64, wrapIvB64
        case recoveryWrappedMkB64, recoveryWrapIvB64, sharePublicKeyB64
        case wrappedSharePrivateKeyB64, sharePrivateKeyIvB64, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyVersion = try c.decodeIfPresent(Int.self, forKey: .keyVersion) ?? 1
        kdfParams = try c.decode(VaultKdfParams.self, forKey: .kdfParams)
        kdfSaltB64 = try c.decode(String.self, forKey: .kdfSaltB64)
        wrappedMasterKeyB64 = try c.decode(String.self, forKey: .wrappedMasterKeyB64)
        wrapIvB64 = try c.decode(String.self, forKey: .wrapIvB64)
        recoveryWrappedMkB64 = try c.decodeIfPresent(String.self, forKey: .recoveryWrappedMkB64)
        recoveryWrapIvB64 = try c.decodeIfPresent(String.self, forKey: .recoveryWrapIvB64)
        sharePublicKeyB64 = try c.decodeIfPresent(String.self, forKey: .sharePublicKeyB64)
        wrappedSharePrivateKeyB64 = try c.decodeIfPresent(String.self, forKey: .wrappedSharePrivateKeyB64)
        sharePrivateKeyIvB64 = try c.decodeIfPresent(String.self, forKey: .sharePrivateKeyIvB64)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }
}

public struct VaultSetupPayload: Codable, Equatable, Sendable {
    public let kdfParams: VaultKdfParams
    public let kdfSaltB64: String
    public let wrappedMasterKeyB64: String
    public let wrapIvB64: String
    public let recoveryWrappedMkB64: String
    public let recoveryWrapIvB64: String
    public let sharePublicKeyB64: String?
    public let wrappedSharePrivateKeyB64: String?
    public let sharePrivateKeyIvB64: String?

    public init(
        kdfParams: VaultKdfParams,
        kdfSaltB64: String,
        wrappedMasterKeyB64: String,
        wrapIvB64: String,
        recoveryWrappedMkB64: String,
        recoveryWrapIvB64: String,
        sharePublicKeyB64: String? = nil,
        wrappedSharePrivateKeyB64: String? = nil,
        sharePrivateKeyIvB64: String? = nil
    ) {
        self.kdfParams = kdfParams
        self.kdfSaltB64 = kdfSaltB64
        self.wrappedMasterKeyB64 = wrappedMasterKeyB64
        self.wrapIvB64 = wrapIvB64
        self.recoveryWrappedMkB64 = recoveryWrappedMkB64
        self.recoveryWrapIvB64 = recoveryWrapIvB64
        self.sharePublicKeyB64 = sharePublicKeyB64
        self.wrappedSharePrivateKeyB64 = wrappedSharePrivateKeyB64
        self.sharePrivateKeyIvB64 = sharePrivateKeyIvB64
    }
}

public struct VaultRotatePassphrasePayload: Codable, Equatable, Sendable {
    public let kdfParams: VaultKdfParams
    public let kdfSaltB64: String
    public let wrappedMasterKeyB64: String
    public let wrapIvB64: String

    public init(
        kdfParams: VaultKdfParams,
        kdfSaltB64: String,
        wrappedMasterKeyB64: String,
        wrapIvB64: String
    ) {
        self.kdfParams = kdfParams
        self.kdfSaltB64 = kdfSaltB64
        self.wrappedMasterKeyB64 = wrappedMasterKeyB64
        self.wrapIvB64 = wrapIvB64
    }
}

// MARK: - Media & Metadata

public struct MediaExifInfo: Codable, Equatable, Hashable, Sendable {
    public let cameraMake: String?
    public let cameraModel: String?
    public let lensModel: String?
    public let focalLength: String?
    public let aperture: String?
    public let iso: Int?
    public let exposureTime: String?
    public let latitude: Double?
    public let longitude: Double?
    public let orientation: Int?

    public init(
        cameraMake: String? = nil,
        cameraModel: String? = nil,
        lensModel: String? = nil,
        focalLength: String? = nil,
        aperture: String? = nil,
        iso: Int? = nil,
        exposureTime: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        orientation: Int? = nil
    ) {
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.focalLength = focalLength
        self.aperture = aperture
        self.iso = iso
        self.exposureTime = exposureTime
        self.latitude = latitude
        self.longitude = longitude
        self.orientation = orientation
    }
}

public struct EncryptedMediaMetadata: Codable, Equatable, Hashable, Sendable {
    public let filename: String
    public let mimeType: String
    public let originalSize: Int64
    public let durationSec: Double?
    public let exif: MediaExifInfo?
    public let tags: [String]
    public let description: String?
    public let uploadQuality: String? // "original" | "storage_saver"
    public let savedBytes: Int64?

    public init(
        filename: String,
        mimeType: String,
        originalSize: Int64,
        durationSec: Double? = nil,
        exif: MediaExifInfo? = nil,
        tags: [String] = [],
        description: String? = nil,
        uploadQuality: String? = nil,
        savedBytes: Int64? = nil
    ) {
        self.filename = filename
        self.mimeType = mimeType
        self.originalSize = originalSize
        self.durationSec = durationSec
        self.exif = exif
        self.tags = tags
        self.description = description
        self.uploadQuality = uploadQuality
        self.savedBytes = savedBytes
    }

    enum CodingKeys: String, CodingKey {
        case filename, mimeType, originalSize, durationSec, exif, tags, description, uploadQuality, savedBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filename = try c.decode(String.self, forKey: .filename)
        mimeType = try c.decode(String.self, forKey: .mimeType)
        originalSize = try c.decode(Int64.self, forKey: .originalSize)
        durationSec = try c.decodeIfPresent(Double.self, forKey: .durationSec)
        exif = try c.decodeIfPresent(MediaExifInfo.self, forKey: .exif)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description)
        uploadQuality = try c.decodeIfPresent(String.self, forKey: .uploadQuality)
        savedBytes = try c.decodeIfPresent(Int64.self, forKey: .savedBytes)
    }
}

public struct MediaItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let userId: String
    public let mediaType: String // "photo" | "video"
    public let isEncrypted: Bool
    public let filename: String?
    public let mimeType: String?
    public let sizeBytes: Int64
    public let encryptedSizeBytes: Int64?
    public let width: Int?
    public let height: Int?
    public let durationSec: Double?
    public let takenAt: String
    public let createdAt: String
    public let isFavorite: Bool
    public let hasThumb: Bool
    public let storageStatus: String
    public let uploadQuality: String
    public let deletedAt: String?
    public let exif: MediaExifInfo?
    public let tags: [String]
    public let encryptedFileKeyB64: String?
    public let fileKeyIvB64: String?
    public let encryptedMetadataB64: String?
    public let metadataIvB64: String?
    public let cryptoVersion: Int?
    public let albumIds: [String]?
    public let placeName: String?
    public let sharedEncryptedFileKeyB64: String?
    public let sharedFileKeyIvB64: String?
    public let ownerDisplayName: String?
    public let ownerUsername: String?

    public var isVideo: Bool { mediaType == "video" }
    public var effectiveSizeBytes: Int64 { encryptedSizeBytes ?? sizeBytes }

    public func addingAlbumId(_ albumId: String) -> MediaItem {
        let existing = albumIds ?? []
        if existing.contains(albumId) { return self }
        return MediaItem(
            id: id,
            userId: userId,
            mediaType: mediaType,
            isEncrypted: isEncrypted,
            filename: filename,
            mimeType: mimeType,
            sizeBytes: sizeBytes,
            encryptedSizeBytes: encryptedSizeBytes,
            width: width,
            height: height,
            durationSec: durationSec,
            takenAt: takenAt,
            createdAt: createdAt,
            isFavorite: isFavorite,
            hasThumb: hasThumb,
            storageStatus: storageStatus,
            uploadQuality: uploadQuality,
            deletedAt: deletedAt,
            exif: exif,
            tags: tags,
            encryptedFileKeyB64: encryptedFileKeyB64,
            fileKeyIvB64: fileKeyIvB64,
            encryptedMetadataB64: encryptedMetadataB64,
            metadataIvB64: metadataIvB64,
            cryptoVersion: cryptoVersion,
            albumIds: existing + [albumId],
            placeName: placeName,
            sharedEncryptedFileKeyB64: sharedEncryptedFileKeyB64,
            sharedFileKeyIvB64: sharedFileKeyIvB64,
            ownerDisplayName: ownerDisplayName,
            ownerUsername: ownerUsername
        )
    }

    public init(
        id: String,
        userId: String = "",
        mediaType: String = "photo",
        isEncrypted: Bool = false,
        filename: String? = nil,
        mimeType: String? = nil,
        sizeBytes: Int64 = 0,
        encryptedSizeBytes: Int64? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationSec: Double? = nil,
        takenAt: String = "",
        createdAt: String = "",
        isFavorite: Bool = false,
        hasThumb: Bool = false,
        storageStatus: String = "synced",
        uploadQuality: String = "original",
        deletedAt: String? = nil,
        exif: MediaExifInfo? = nil,
        tags: [String] = [],
        encryptedFileKeyB64: String? = nil,
        fileKeyIvB64: String? = nil,
        encryptedMetadataB64: String? = nil,
        metadataIvB64: String? = nil,
        cryptoVersion: Int? = nil,
        albumIds: [String]? = nil,
        placeName: String? = nil,
        sharedEncryptedFileKeyB64: String? = nil,
        sharedFileKeyIvB64: String? = nil,
        ownerDisplayName: String? = nil,
        ownerUsername: String? = nil
    ) {
        self.id = id
        self.userId = userId
        self.mediaType = mediaType
        self.isEncrypted = isEncrypted
        self.filename = filename
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.encryptedSizeBytes = encryptedSizeBytes
        self.width = width
        self.height = height
        self.durationSec = durationSec
        self.takenAt = takenAt
        self.createdAt = createdAt
        self.isFavorite = isFavorite
        self.hasThumb = hasThumb
        self.storageStatus = storageStatus
        self.uploadQuality = uploadQuality
        self.deletedAt = deletedAt
        self.exif = exif
        self.tags = tags
        self.encryptedFileKeyB64 = encryptedFileKeyB64
        self.fileKeyIvB64 = fileKeyIvB64
        self.encryptedMetadataB64 = encryptedMetadataB64
        self.metadataIvB64 = metadataIvB64
        self.cryptoVersion = cryptoVersion
        self.albumIds = albumIds
        self.placeName = placeName
        self.sharedEncryptedFileKeyB64 = sharedEncryptedFileKeyB64
        self.sharedFileKeyIvB64 = sharedFileKeyIvB64
        self.ownerDisplayName = ownerDisplayName
        self.ownerUsername = ownerUsername
    }

    enum CodingKeys: String, CodingKey {
        case id, userId, mediaType, isEncrypted, filename, mimeType, sizeBytes, encryptedSizeBytes
        case width, height, durationSec, takenAt, createdAt, isFavorite, hasThumb, storageStatus
        case uploadQuality, deletedAt, exif, tags, encryptedFileKeyB64, fileKeyIvB64
        case encryptedMetadataB64, metadataIvB64, cryptoVersion, albumIds, placeName
        case sharedEncryptedFileKeyB64, sharedFileKeyIvB64, ownerDisplayName, ownerUsername
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        mediaType = try c.decodeIfPresent(String.self, forKey: .mediaType) ?? "photo"
        isEncrypted = try c.decodeIfPresent(Bool.self, forKey: .isEncrypted) ?? false
        filename = try c.decodeIfPresent(String.self, forKey: .filename)
        mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType)
        sizeBytes = try c.decodeIfPresent(Int64.self, forKey: .sizeBytes) ?? 0
        encryptedSizeBytes = try c.decodeIfPresent(Int64.self, forKey: .encryptedSizeBytes)
        width = try c.decodeIfPresent(Int.self, forKey: .width)
        height = try c.decodeIfPresent(Int.self, forKey: .height)
        durationSec = try c.decodeIfPresent(Double.self, forKey: .durationSec)
        takenAt = try c.decodeIfPresent(String.self, forKey: .takenAt) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        hasThumb = try c.decodeIfPresent(Bool.self, forKey: .hasThumb) ?? false
        storageStatus = try c.decodeIfPresent(String.self, forKey: .storageStatus) ?? "synced"
        uploadQuality = try c.decodeIfPresent(String.self, forKey: .uploadQuality) ?? "original"
        deletedAt = try c.decodeIfPresent(String.self, forKey: .deletedAt)
        exif = try c.decodeIfPresent(MediaExifInfo.self, forKey: .exif)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        encryptedFileKeyB64 = try c.decodeIfPresent(String.self, forKey: .encryptedFileKeyB64)
        fileKeyIvB64 = try c.decodeIfPresent(String.self, forKey: .fileKeyIvB64)
        encryptedMetadataB64 = try c.decodeIfPresent(String.self, forKey: .encryptedMetadataB64)
        metadataIvB64 = try c.decodeIfPresent(String.self, forKey: .metadataIvB64)
        cryptoVersion = try c.decodeIfPresent(Int.self, forKey: .cryptoVersion)
        albumIds = try c.decodeIfPresent([String].self, forKey: .albumIds)
        placeName = try c.decodeIfPresent(String.self, forKey: .placeName)
        sharedEncryptedFileKeyB64 = try c.decodeIfPresent(String.self, forKey: .sharedEncryptedFileKeyB64)
        sharedFileKeyIvB64 = try c.decodeIfPresent(String.self, forKey: .sharedFileKeyIvB64)
        ownerDisplayName = try c.decodeIfPresent(String.self, forKey: .ownerDisplayName)
        ownerUsername = try c.decodeIfPresent(String.self, forKey: .ownerUsername)
    }
}

public struct MediaListResponse: Codable, Sendable {
    public let items: [MediaItem]
    public let nextCursor: String?
    public let totalCount: Int

    public init(items: [MediaItem], nextCursor: String? = nil, totalCount: Int = 0) {
        self.items = items
        self.nextCursor = nextCursor
        self.totalCount = totalCount
    }

    enum CodingKeys: String, CodingKey { case items, nextCursor, totalCount }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([MediaItem].self, forKey: .items) ?? []
        nextCursor = try c.decodeIfPresent(String.self, forKey: .nextCursor)
        totalCount = try c.decodeIfPresent(Int.self, forKey: .totalCount) ?? items.count
    }
}

public struct TimelineBucket: Codable, Equatable, Sendable {
    public let month: String
    public let count: Int
}

public struct TimelineBucketsResponse: Codable, Sendable {
    public let buckets: [TimelineBucket]
}

// MARK: - Albums & Sharing

public struct WrappedAlbumShareKey: Codable, Equatable, Hashable, Sendable {
    public let wrappedAskB64: String
    public let askIvB64: String
    public let ephemeralPubB64: String
    public let askVersion: Int

    public init(wrappedAskB64: String, askIvB64: String, ephemeralPubB64: String, askVersion: Int = 1) {
        self.wrappedAskB64 = wrappedAskB64
        self.askIvB64 = askIvB64
        self.ephemeralPubB64 = ephemeralPubB64
        self.askVersion = askVersion
    }

    enum CodingKeys: String, CodingKey { case wrappedAskB64, askIvB64, ephemeralPubB64, askVersion }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wrappedAskB64 = try c.decode(String.self, forKey: .wrappedAskB64)
        askIvB64 = try c.decode(String.self, forKey: .askIvB64)
        ephemeralPubB64 = try c.decode(String.self, forKey: .ephemeralPubB64)
        askVersion = try c.decodeIfPresent(Int.self, forKey: .askVersion) ?? 1
    }
}

public struct AlbumMemberAvatar: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let userId: String
    public let username: String
    public let displayName: String
    public let hasAvatar: Bool
    public let avatarUpdatedAt: String?

    public var id: String { userId }

    public init(
        userId: String,
        username: String,
        displayName: String,
        hasAvatar: Bool = false,
        avatarUpdatedAt: String? = nil
    ) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.hasAvatar = hasAvatar
        self.avatarUpdatedAt = avatarUpdatedAt
    }

    enum CodingKeys: String, CodingKey {
        case userId, username, displayName, hasAvatar, avatarUpdatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? username
        hasAvatar = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        avatarUpdatedAt = try c.decodeIfPresent(String.self, forKey: .avatarUpdatedAt)
    }
}

public struct AlbumSummary: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
    public let coverMediaId: String?
    public let coverIsEncrypted: Bool
    public let itemCount: Int
    public let createdAt: String
    public let updatedAt: String
    public let isShared: Bool
    public let shareCount: Int
    public let hasPublicLink: Bool
    public let isSharedWithMe: Bool
    public let ownerId: String?
    public let ownerUsername: String?
    public let ownerDisplayName: String?
    public let ownerHasAvatar: Bool?
    public let ownerAvatarUpdatedAt: String?
    public let canUpload: Bool
    public let allowDownload: Bool
    public let includeEncrypted: Bool
    public let ownerWrappedAskB64: String?
    public let ownerAskIvB64: String?
    public let askVersion: Int
    public let needsKeySync: Bool
    public let recipientWrappedAsk: WrappedAlbumShareKey?
    public let sharedMembers: [AlbumMemberAvatar]

    public init(
        id: String,
        name: String,
        description: String = "",
        coverMediaId: String? = nil,
        coverIsEncrypted: Bool = false,
        itemCount: Int = 0,
        createdAt: String = "",
        updatedAt: String = "",
        isShared: Bool = false,
        shareCount: Int = 0,
        hasPublicLink: Bool = false,
        isSharedWithMe: Bool = false,
        ownerId: String? = nil,
        ownerUsername: String? = nil,
        ownerDisplayName: String? = nil,
        ownerHasAvatar: Bool? = nil,
        ownerAvatarUpdatedAt: String? = nil,
        canUpload: Bool = true,
        allowDownload: Bool = true,
        includeEncrypted: Bool = true,
        ownerWrappedAskB64: String? = nil,
        ownerAskIvB64: String? = nil,
        askVersion: Int = 0,
        needsKeySync: Bool = false,
        recipientWrappedAsk: WrappedAlbumShareKey? = nil,
        sharedMembers: [AlbumMemberAvatar] = []
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.coverMediaId = coverMediaId
        self.coverIsEncrypted = coverIsEncrypted
        self.itemCount = itemCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isShared = isShared
        self.shareCount = shareCount
        self.hasPublicLink = hasPublicLink
        self.isSharedWithMe = isSharedWithMe
        self.ownerId = ownerId
        self.ownerUsername = ownerUsername
        self.ownerDisplayName = ownerDisplayName
        self.ownerHasAvatar = ownerHasAvatar
        self.ownerAvatarUpdatedAt = ownerAvatarUpdatedAt
        self.canUpload = canUpload
        self.allowDownload = allowDownload
        self.includeEncrypted = includeEncrypted
        self.ownerWrappedAskB64 = ownerWrappedAskB64
        self.ownerAskIvB64 = ownerAskIvB64
        self.askVersion = askVersion
        self.needsKeySync = needsKeySync
        self.recipientWrappedAsk = recipientWrappedAsk
        self.sharedMembers = sharedMembers
    }

    enum CodingKeys: String, CodingKey {
        case id, name, description, coverMediaId, coverIsEncrypted, itemCount, createdAt, updatedAt
        case isShared, shareCount, hasPublicLink, isSharedWithMe, ownerId, ownerUsername
        case ownerDisplayName, ownerHasAvatar, ownerAvatarUpdatedAt, canUpload, allowDownload, includeEncrypted, ownerWrappedAskB64
        case ownerAskIvB64, askVersion, needsKeySync, recipientWrappedAsk, sharedMembers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        coverMediaId = try c.decodeIfPresent(String.self, forKey: .coverMediaId)
        coverIsEncrypted = try c.decodeIfPresent(Bool.self, forKey: .coverIsEncrypted) ?? false
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        isShared = try c.decodeIfPresent(Bool.self, forKey: .isShared) ?? false
        shareCount = try c.decodeIfPresent(Int.self, forKey: .shareCount) ?? 0
        hasPublicLink = try c.decodeIfPresent(Bool.self, forKey: .hasPublicLink) ?? false
        isSharedWithMe = try c.decodeIfPresent(Bool.self, forKey: .isSharedWithMe) ?? false
        ownerId = try c.decodeIfPresent(String.self, forKey: .ownerId)
        ownerUsername = try c.decodeIfPresent(String.self, forKey: .ownerUsername)
        ownerDisplayName = try c.decodeIfPresent(String.self, forKey: .ownerDisplayName)
        ownerHasAvatar = try c.decodeIfPresent(Bool.self, forKey: .ownerHasAvatar)
        ownerAvatarUpdatedAt = try c.decodeIfPresent(String.self, forKey: .ownerAvatarUpdatedAt)
        canUpload = try c.decodeIfPresent(Bool.self, forKey: .canUpload) ?? true
        allowDownload = try c.decodeIfPresent(Bool.self, forKey: .allowDownload) ?? true
        includeEncrypted = try c.decodeIfPresent(Bool.self, forKey: .includeEncrypted) ?? true
        ownerWrappedAskB64 = try c.decodeIfPresent(String.self, forKey: .ownerWrappedAskB64)
        ownerAskIvB64 = try c.decodeIfPresent(String.self, forKey: .ownerAskIvB64)
        askVersion = try c.decodeIfPresent(Int.self, forKey: .askVersion) ?? 0
        needsKeySync = try c.decodeIfPresent(Bool.self, forKey: .needsKeySync) ?? false
        recipientWrappedAsk = try c.decodeIfPresent(WrappedAlbumShareKey.self, forKey: .recipientWrappedAsk)
        sharedMembers = try c.decodeIfPresent([AlbumMemberAvatar].self, forKey: .sharedMembers) ?? []
    }
}

public struct ShareableUser: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String
    public let hasAvatar: Bool
    public let avatarUpdatedAt: String?
    public let hasVault: Bool
    public let sharePublicKeyB64: String?

    enum CodingKeys: String, CodingKey {
        case id, username, displayName, hasAvatar, avatarUpdatedAt, hasVault, sharePublicKeyB64
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? username
        hasAvatar = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        avatarUpdatedAt = try c.decodeIfPresent(String.self, forKey: .avatarUpdatedAt)
        hasVault = try c.decodeIfPresent(Bool.self, forKey: .hasVault) ?? false
        sharePublicKeyB64 = try c.decodeIfPresent(String.self, forKey: .sharePublicKeyB64)
    }
}

public struct AlbumShareRecipient: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let albumId: String
    public let userId: String
    public let username: String
    public let displayName: String
    public let hasAvatar: Bool
    public let avatarUpdatedAt: String?
    public let hasVault: Bool
    public let sharePublicKeyB64: String?
    public let canUpload: Bool
    public let allowDownload: Bool
    public let includeEncrypted: Bool
    public let hasWrappedAsk: Bool
    public let askVersion: Int
    public let createdAt: String
    public let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, albumId, userId, username, displayName, hasAvatar, avatarUpdatedAt
        case hasVault, sharePublicKeyB64, canUpload, allowDownload, includeEncrypted
        case hasWrappedAsk, askVersion, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId) ?? ""
        userId = try c.decode(String.self, forKey: .userId)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? username
        hasAvatar = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        avatarUpdatedAt = try c.decodeIfPresent(String.self, forKey: .avatarUpdatedAt)
        hasVault = try c.decodeIfPresent(Bool.self, forKey: .hasVault) ?? false
        sharePublicKeyB64 = try c.decodeIfPresent(String.self, forKey: .sharePublicKeyB64)
        canUpload = try c.decodeIfPresent(Bool.self, forKey: .canUpload) ?? false
        allowDownload = try c.decodeIfPresent(Bool.self, forKey: .allowDownload) ?? true
        includeEncrypted = try c.decodeIfPresent(Bool.self, forKey: .includeEncrypted) ?? false
        hasWrappedAsk = try c.decodeIfPresent(Bool.self, forKey: .hasWrappedAsk) ?? false
        askVersion = try c.decodeIfPresent(Int.self, forKey: .askVersion) ?? 0
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }
}

public struct AlbumPublicLink: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let albumId: String
    public let token: String
    public let label: String
    public let hasPassword: Bool
    public let expiresAt: String?
    public let allowDownload: Bool
    public let includeEncrypted: Bool
    public let isActive: Bool
    public let createdAt: String
    public let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, albumId, token, label, hasPassword, expiresAt, allowDownload
        case includeEncrypted, isActive, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId) ?? ""
        token = try c.decode(String.self, forKey: .token)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        hasPassword = try c.decodeIfPresent(Bool.self, forKey: .hasPassword) ?? false
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        allowDownload = try c.decodeIfPresent(Bool.self, forKey: .allowDownload) ?? true
        includeEncrypted = try c.decodeIfPresent(Bool.self, forKey: .includeEncrypted) ?? false
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }
}

public struct AlbumShareDetails: Codable, Equatable, Sendable {
    public let albumId: String
    public let ownerWrappedAskB64: String?
    public let ownerAskIvB64: String?
    public let askVersion: Int
    public let encryptedItemCount: Int
    public let wrappedItemCount: Int
    public let recipients: [AlbumShareRecipient]
    public let publicLinks: [AlbumPublicLink]

    enum CodingKeys: String, CodingKey {
        case albumId, ownerWrappedAskB64, ownerAskIvB64, askVersion
        case encryptedItemCount, wrappedItemCount, recipients, publicLinks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albumId = try c.decode(String.self, forKey: .albumId)
        ownerWrappedAskB64 = try c.decodeIfPresent(String.self, forKey: .ownerWrappedAskB64)
        ownerAskIvB64 = try c.decodeIfPresent(String.self, forKey: .ownerAskIvB64)
        askVersion = try c.decodeIfPresent(Int.self, forKey: .askVersion) ?? 0
        encryptedItemCount = try c.decodeIfPresent(Int.self, forKey: .encryptedItemCount) ?? 0
        wrappedItemCount = try c.decodeIfPresent(Int.self, forKey: .wrappedItemCount) ?? 0
        recipients = try c.decodeIfPresent([AlbumShareRecipient].self, forKey: .recipients) ?? []
        publicLinks = try c.decodeIfPresent([AlbumPublicLink].self, forKey: .publicLinks) ?? []
    }
}

public struct ShareableUsersResponse: Codable, Sendable {
    public let users: [ShareableUser]
    enum CodingKeys: String, CodingKey { case users }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        users = try c.decodeIfPresent([ShareableUser].self, forKey: .users) ?? []
    }
}

public struct AlbumShareDetailsResponse: Codable, Sendable {
    public let shares: AlbumShareDetails
}

public struct CreatePublicLinkResponse: Codable, Sendable {
    public let link: AlbumPublicLink
    public let shares: AlbumShareDetails
}

// MARK: - Uploads

public struct DuplicateMatch: Codable, Equatable, Sendable {
    public let id: String
    public let takenAt: String
    public let filename: String?
    public let isEncrypted: Bool

    enum CodingKeys: String, CodingKey { case id, takenAt, filename, isEncrypted }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        takenAt = try c.decodeIfPresent(String.self, forKey: .takenAt) ?? ""
        filename = try c.decodeIfPresent(String.self, forKey: .filename)
        isEncrypted = try c.decodeIfPresent(Bool.self, forKey: .isEncrypted) ?? false
    }
}

public struct CheckDuplicateResponse: Codable, Sendable {
    public let duplicate: DuplicateMatch?
}

public struct DirectMediaUrlResponse: Codable, Sendable {
    public let url: String?
    public let expiresAt: String?
    public let sizeBytes: Int64

    enum CodingKeys: String, CodingKey { case url, expiresAt, sizeBytes }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        sizeBytes = try c.decodeIfPresent(Int64.self, forKey: .sizeBytes) ?? 0
    }
}

public struct InitUploadPayload: Codable, Sendable {
    public let isEncrypted: Bool
    public let mediaType: String
    public let filename: String?
    public let mimeType: String?
    public let totalBytes: Int64
    public let originalSizeBytes: Int64
    public let contentHash: String
    public let width: Int?
    public let height: Int?
    public let durationSec: Double?
    public let takenAt: String?
    public let encryptedFileKeyB64: String?
    public let fileKeyIvB64: String?
    public let encryptedMetadataB64: String?
    public let metadataIvB64: String?
    public let cryptoVersion: Int?
    public let albumId: String?
    public let uploadQuality: String?
    public let sharedEncryptedFileKeyB64: String?
    public let sharedFileKeyIvB64: String?
    public let sharedAskVersion: Int?

    public init(
        isEncrypted: Bool,
        mediaType: String,
        filename: String? = nil,
        mimeType: String? = nil,
        totalBytes: Int64,
        originalSizeBytes: Int64,
        contentHash: String,
        width: Int? = nil,
        height: Int? = nil,
        durationSec: Double? = nil,
        takenAt: String? = nil,
        encryptedFileKeyB64: String? = nil,
        fileKeyIvB64: String? = nil,
        encryptedMetadataB64: String? = nil,
        metadataIvB64: String? = nil,
        cryptoVersion: Int? = nil,
        albumId: String? = nil,
        uploadQuality: String? = nil,
        sharedEncryptedFileKeyB64: String? = nil,
        sharedFileKeyIvB64: String? = nil,
        sharedAskVersion: Int? = nil
    ) {
        self.isEncrypted = isEncrypted
        self.mediaType = mediaType
        self.filename = filename
        self.mimeType = mimeType
        self.totalBytes = totalBytes
        self.originalSizeBytes = originalSizeBytes
        self.contentHash = contentHash
        self.width = width
        self.height = height
        self.durationSec = durationSec
        self.takenAt = takenAt
        self.encryptedFileKeyB64 = encryptedFileKeyB64
        self.fileKeyIvB64 = fileKeyIvB64
        self.encryptedMetadataB64 = encryptedMetadataB64
        self.metadataIvB64 = metadataIvB64
        self.cryptoVersion = cryptoVersion
        self.albumId = albumId
        self.uploadQuality = uploadQuality
        self.sharedEncryptedFileKeyB64 = sharedEncryptedFileKeyB64
        self.sharedFileKeyIvB64 = sharedFileKeyIvB64
        self.sharedAskVersion = sharedAskVersion
    }
}

public struct InitUploadResponse: Codable, Sendable {
    public let uploadId: String
    public let chunkSize: Int
    public let uploadedBytes: Int64
    public let duplicateOf: DuplicateMatch?

    enum CodingKeys: String, CodingKey { case uploadId, chunkSize, uploadedBytes, duplicateOf }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uploadId = try c.decode(String.self, forKey: .uploadId)
        chunkSize = try c.decodeIfPresent(Int.self, forKey: .chunkSize) ?? (5 * 1024 * 1024)
        uploadedBytes = try c.decodeIfPresent(Int64.self, forKey: .uploadedBytes) ?? 0
        duplicateOf = try c.decodeIfPresent(DuplicateMatch.self, forKey: .duplicateOf)
    }
}

public struct UploadChunkResponse: Codable, Sendable {
    public let uploadedBytes: Int64
    public let totalBytes: Int64
}

public struct CompleteUploadResponse: Codable, Sendable {
    public let item: MediaItem
}

// MARK: - Memories & Places

public struct MemoryYearGroup: Codable, Equatable, Sendable, Identifiable {
    public let year: Int
    public let yearsAgo: Int
    public let items: [MediaItem]

    public var id: Int { year }

    public init(year: Int, yearsAgo: Int, items: [MediaItem] = []) {
        self.year = year
        self.yearsAgo = yearsAgo
        self.items = items
    }

    enum CodingKeys: String, CodingKey { case year, yearsAgo, items }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        year = try c.decode(Int.self, forKey: .year)
        yearsAgo = try c.decode(Int.self, forKey: .yearsAgo)
        items = try c.decodeIfPresent([MediaItem].self, forKey: .items) ?? []
    }
}

public struct MemoriesResponse: Codable, Sendable {
    public let month: Int
    public let day: Int
    public let years: [MemoryYearGroup]

    enum CodingKeys: String, CodingKey { case month, day, years }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = try c.decodeIfPresent(Int.self, forKey: .month) ?? 0
        day = try c.decodeIfPresent(Int.self, forKey: .day) ?? 0
        years = try c.decodeIfPresent([MemoryYearGroup].self, forKey: .years) ?? []
    }
}

public struct PlacesResponse: Codable, Sendable {
    public let items: [MediaItem]
    enum CodingKeys: String, CodingKey { case items }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([MediaItem].self, forKey: .items) ?? []
    }
}

public struct PlaceNameResponse: Codable, Equatable, Sendable {
    public let label: String?
    public let establishment: String?
    public let addressLine: String?
    public let city: String?
    public let region: String?
    public let country: String?
}

// MARK: - Admin & System

public struct StorageHealthInfo: Codable, Equatable, Sendable {
    public let driver: String
    public let target: String
    public let ok: Bool
    public let message: String
    public let totalBytes: Int64?
    public let usedBytes: Int64?
    public let freeBytes: Int64?
    public let pendingSyncCount: Int
    public let failedSyncCount: Int
    public let checkedAt: String

    enum CodingKeys: String, CodingKey {
        case driver, target, ok, message, totalBytes, usedBytes, freeBytes
        case pendingSyncCount, failedSyncCount, checkedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        driver = try c.decodeIfPresent(String.self, forKey: .driver) ?? "filesystem"
        target = try c.decodeIfPresent(String.self, forKey: .target) ?? ""
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes)
        usedBytes = try c.decodeIfPresent(Int64.self, forKey: .usedBytes)
        freeBytes = try c.decodeIfPresent(Int64.self, forKey: .freeBytes)
        pendingSyncCount = try c.decodeIfPresent(Int.self, forKey: .pendingSyncCount) ?? 0
        failedSyncCount = try c.decodeIfPresent(Int.self, forKey: .failedSyncCount) ?? 0
        checkedAt = try c.decodeIfPresent(String.self, forKey: .checkedAt) ?? ""
    }
}

public struct AdminUserSummary: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String
    public let role: String
    public let quotaBytes: Int64
    public let usedBytes: Int64
    public let encryptByDefault: Bool
    public let autoLockMinutes: Int
    public let hasAvatar: Bool
    public let avatarUpdatedAt: String?
    public let hasVault: Bool
    public let isDisabled: Bool
    public let hideFromShareSearch: Bool
    public let setupWizardCompleted: Bool
    public let createdAt: String
    public let mediaCount: Int
    public let encryptedCount: Int
    public let photoCount: Int
    public let videoCount: Int
    public let albumCount: Int
    public let trashCount: Int
    public let trashBytes: Int64
    public let activeSessionCount: Int
    public let lastActiveAt: String?

    enum CodingKeys: String, CodingKey {
        case id, username, displayName, role, quotaBytes, usedBytes, encryptByDefault
        case autoLockMinutes, hasAvatar, avatarUpdatedAt, hasVault, isDisabled
        case hideFromShareSearch, setupWizardCompleted, createdAt, mediaCount
        case encryptedCount, photoCount, videoCount, albumCount, trashCount
        case trashBytes, activeSessionCount, lastActiveAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? username
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "user"
        quotaBytes = try c.decodeIfPresent(Int64.self, forKey: .quotaBytes) ?? 0
        usedBytes = try c.decodeIfPresent(Int64.self, forKey: .usedBytes) ?? 0
        encryptByDefault = try c.decodeIfPresent(Bool.self, forKey: .encryptByDefault) ?? false
        autoLockMinutes = try c.decodeIfPresent(Int.self, forKey: .autoLockMinutes) ?? 30
        hasAvatar = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        avatarUpdatedAt = try c.decodeIfPresent(String.self, forKey: .avatarUpdatedAt)
        hasVault = try c.decodeIfPresent(Bool.self, forKey: .hasVault) ?? false
        isDisabled = try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
        hideFromShareSearch = try c.decodeIfPresent(Bool.self, forKey: .hideFromShareSearch) ?? false
        setupWizardCompleted = try c.decodeIfPresent(Bool.self, forKey: .setupWizardCompleted) ?? false
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        mediaCount = try c.decodeIfPresent(Int.self, forKey: .mediaCount) ?? 0
        encryptedCount = try c.decodeIfPresent(Int.self, forKey: .encryptedCount) ?? 0
        photoCount = try c.decodeIfPresent(Int.self, forKey: .photoCount) ?? 0
        videoCount = try c.decodeIfPresent(Int.self, forKey: .videoCount) ?? 0
        albumCount = try c.decodeIfPresent(Int.self, forKey: .albumCount) ?? 0
        trashCount = try c.decodeIfPresent(Int.self, forKey: .trashCount) ?? 0
        trashBytes = try c.decodeIfPresent(Int64.self, forKey: .trashBytes) ?? 0
        activeSessionCount = try c.decodeIfPresent(Int.self, forKey: .activeSessionCount) ?? 0
        lastActiveAt = try c.decodeIfPresent(String.self, forKey: .lastActiveAt)
    }
}

public struct AdminUploadTimelinePoint: Codable, Equatable, Sendable, Identifiable {
    public let date: String
    public let count: Int
    public let bytes: Int64
    public let photos: Int
    public let videos: Int
    public var id: String { date }

    enum CodingKeys: String, CodingKey { case date, count, bytes, photos, videos }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(String.self, forKey: .date)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        bytes = try c.decodeIfPresent(Int64.self, forKey: .bytes) ?? 0
        photos = try c.decodeIfPresent(Int.self, forKey: .photos) ?? 0
        videos = try c.decodeIfPresent(Int.self, forKey: .videos) ?? 0
    }
}

public struct AdminOverviewTotals: Codable, Equatable, Sendable {
    public let users: Int
    public let activeUsers: Int
    public let disabledUsers: Int
    public let adminUsers: Int
    public let vaultUsers: Int
    public let mediaCount: Int
    public let photoCount: Int
    public let videoCount: Int
    public let encryptedCount: Int
    public let unencryptedCount: Int
    public let storageSaverCount: Int
    public let originalQualityCount: Int
    public let usedBytes: Int64
    public let photoBytes: Int64
    public let videoBytes: Int64
    public let encryptedBytes: Int64
    public let trashCount: Int
    public let trashBytes: Int64
    public let albumCount: Int
    public let sharedAlbumCount: Int
    public let publicLinkCount: Int
    public let activeSessions: Int
    public let activeUploadSessions: Int

    public init(
        users: Int = 0, activeUsers: Int = 0, disabledUsers: Int = 0, adminUsers: Int = 0,
        vaultUsers: Int = 0, mediaCount: Int = 0, photoCount: Int = 0, videoCount: Int = 0,
        encryptedCount: Int = 0, unencryptedCount: Int = 0, storageSaverCount: Int = 0,
        originalQualityCount: Int = 0, usedBytes: Int64 = 0, photoBytes: Int64 = 0,
        videoBytes: Int64 = 0, encryptedBytes: Int64 = 0, trashCount: Int = 0, trashBytes: Int64 = 0,
        albumCount: Int = 0, sharedAlbumCount: Int = 0, publicLinkCount: Int = 0,
        activeSessions: Int = 0, activeUploadSessions: Int = 0
    ) {
        self.users = users; self.activeUsers = activeUsers; self.disabledUsers = disabledUsers
        self.adminUsers = adminUsers; self.vaultUsers = vaultUsers; self.mediaCount = mediaCount
        self.photoCount = photoCount; self.videoCount = videoCount; self.encryptedCount = encryptedCount
        self.unencryptedCount = unencryptedCount; self.storageSaverCount = storageSaverCount
        self.originalQualityCount = originalQualityCount; self.usedBytes = usedBytes
        self.photoBytes = photoBytes; self.videoBytes = videoBytes; self.encryptedBytes = encryptedBytes
        self.trashCount = trashCount; self.trashBytes = trashBytes; self.albumCount = albumCount
        self.sharedAlbumCount = sharedAlbumCount; self.publicLinkCount = publicLinkCount
        self.activeSessions = activeSessions; self.activeUploadSessions = activeUploadSessions
    }

    enum CodingKeys: String, CodingKey {
        case users, activeUsers, disabledUsers, adminUsers, vaultUsers, mediaCount, photoCount
        case videoCount, encryptedCount, unencryptedCount, storageSaverCount, originalQualityCount
        case usedBytes, photoBytes, videoBytes, encryptedBytes, trashCount, trashBytes
        case albumCount, sharedAlbumCount, publicLinkCount, activeSessions, activeUploadSessions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        users = try c.decodeIfPresent(Int.self, forKey: .users) ?? 0
        activeUsers = try c.decodeIfPresent(Int.self, forKey: .activeUsers) ?? 0
        disabledUsers = try c.decodeIfPresent(Int.self, forKey: .disabledUsers) ?? 0
        adminUsers = try c.decodeIfPresent(Int.self, forKey: .adminUsers) ?? 0
        vaultUsers = try c.decodeIfPresent(Int.self, forKey: .vaultUsers) ?? 0
        mediaCount = try c.decodeIfPresent(Int.self, forKey: .mediaCount) ?? 0
        photoCount = try c.decodeIfPresent(Int.self, forKey: .photoCount) ?? 0
        videoCount = try c.decodeIfPresent(Int.self, forKey: .videoCount) ?? 0
        encryptedCount = try c.decodeIfPresent(Int.self, forKey: .encryptedCount) ?? 0
        unencryptedCount = try c.decodeIfPresent(Int.self, forKey: .unencryptedCount) ?? 0
        storageSaverCount = try c.decodeIfPresent(Int.self, forKey: .storageSaverCount) ?? 0
        originalQualityCount = try c.decodeIfPresent(Int.self, forKey: .originalQualityCount) ?? 0
        usedBytes = try c.decodeIfPresent(Int64.self, forKey: .usedBytes) ?? 0
        photoBytes = try c.decodeIfPresent(Int64.self, forKey: .photoBytes) ?? 0
        videoBytes = try c.decodeIfPresent(Int64.self, forKey: .videoBytes) ?? 0
        encryptedBytes = try c.decodeIfPresent(Int64.self, forKey: .encryptedBytes) ?? 0
        trashCount = try c.decodeIfPresent(Int.self, forKey: .trashCount) ?? 0
        trashBytes = try c.decodeIfPresent(Int64.self, forKey: .trashBytes) ?? 0
        albumCount = try c.decodeIfPresent(Int.self, forKey: .albumCount) ?? 0
        sharedAlbumCount = try c.decodeIfPresent(Int.self, forKey: .sharedAlbumCount) ?? 0
        publicLinkCount = try c.decodeIfPresent(Int.self, forKey: .publicLinkCount) ?? 0
        activeSessions = try c.decodeIfPresent(Int.self, forKey: .activeSessions) ?? 0
        activeUploadSessions = try c.decodeIfPresent(Int.self, forKey: .activeUploadSessions) ?? 0
    }
}

public struct AdminSystemRuntime: Codable, Equatable, Sendable {
    public let uptimeSeconds: Int64
    public let nodeVersion: String
    public let dbSizeBytes: Int64
    public let memoryRssBytes: Int64
    public let stagingBytes: Int64
    public let serverTime: String

    public init(
        uptimeSeconds: Int64 = 0,
        nodeVersion: String = "",
        dbSizeBytes: Int64 = 0,
        memoryRssBytes: Int64 = 0,
        stagingBytes: Int64 = 0,
        serverTime: String = ""
    ) {
        self.uptimeSeconds = uptimeSeconds
        self.nodeVersion = nodeVersion
        self.dbSizeBytes = dbSizeBytes
        self.memoryRssBytes = memoryRssBytes
        self.stagingBytes = stagingBytes
        self.serverTime = serverTime
    }

    enum CodingKeys: String, CodingKey {
        case uptimeSeconds, nodeVersion, dbSizeBytes, memoryRssBytes, stagingBytes, serverTime
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uptimeSeconds = try c.decodeIfPresent(Int64.self, forKey: .uptimeSeconds) ?? 0
        nodeVersion = try c.decodeIfPresent(String.self, forKey: .nodeVersion) ?? ""
        dbSizeBytes = try c.decodeIfPresent(Int64.self, forKey: .dbSizeBytes) ?? 0
        memoryRssBytes = try c.decodeIfPresent(Int64.self, forKey: .memoryRssBytes) ?? 0
        stagingBytes = try c.decodeIfPresent(Int64.self, forKey: .stagingBytes) ?? 0
        serverTime = try c.decodeIfPresent(String.self, forKey: .serverTime) ?? ""
    }
}

public struct AdminOverview: Codable, Equatable, Sendable {
    public let totals: AdminOverviewTotals
    public let uploadTimeline: [AdminUploadTimelinePoint]
    public let system: AdminSystemRuntime

    enum CodingKeys: String, CodingKey { case totals, uploadTimeline, system }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totals = try c.decodeIfPresent(AdminOverviewTotals.self, forKey: .totals) ?? AdminOverviewTotals()
        uploadTimeline = try c.decodeIfPresent([AdminUploadTimelinePoint].self, forKey: .uploadTimeline) ?? []
        system = try c.decodeIfPresent(AdminSystemRuntime.self, forKey: .system) ?? AdminSystemRuntime()
    }
}

public struct SystemSettings: Codable, Equatable, Sendable {
    public let allowRegistration: Bool
    public let defaultUserQuotaBytes: Int64
    public let trashRetentionDays: Int
    public let requireEncryption: Bool

    public init(
        allowRegistration: Bool = false,
        defaultUserQuotaBytes: Int64 = 0,
        trashRetentionDays: Int = 30,
        requireEncryption: Bool = true
    ) {
        self.allowRegistration = allowRegistration
        self.defaultUserQuotaBytes = defaultUserQuotaBytes
        self.trashRetentionDays = trashRetentionDays
        self.requireEncryption = requireEncryption
    }

    enum CodingKeys: String, CodingKey { case allowRegistration, defaultUserQuotaBytes, trashRetentionDays, requireEncryption }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        allowRegistration = try c.decodeIfPresent(Bool.self, forKey: .allowRegistration) ?? false
        defaultUserQuotaBytes = try c.decodeIfPresent(Int64.self, forKey: .defaultUserQuotaBytes) ?? 0
        trashRetentionDays = try c.decodeIfPresent(Int.self, forKey: .trashRetentionDays) ?? 30
        requireEncryption = try c.decodeIfPresent(Bool.self, forKey: .requireEncryption) ?? true
    }
}

public struct LoginParamsResponse: Codable, Equatable, Sendable {
    public let authKeyVersion: Int
    public let authKdfSaltB64: String?
    public let kdfParams: VaultKdfParams

    enum CodingKeys: String, CodingKey { case authKeyVersion, authKdfSaltB64, kdfParams }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        authKeyVersion = try c.decodeIfPresent(Int.self, forKey: .authKeyVersion) ?? 0
        authKdfSaltB64 = try c.decodeIfPresent(String.self, forKey: .authKdfSaltB64)
        kdfParams = try c.decodeIfPresent(VaultKdfParams.self, forKey: .kdfParams) ?? VaultKdfParams()
    }
}

public struct ChangePasswordResponse: Codable, Sendable {
    public let ok: Bool
    public let user: UserProfile?
}

public struct CheckMediaExistsResponse: Codable, Sendable {
    public let existingIds: [String]
}

public struct EncryptedSearchIndexEntry: Codable, Equatable, Sendable {
    public let mediaId: String
    public let modelId: String
    public let encryptedBlobB64: String
    public let ivB64: String
    public let updatedAt: String

    public init(mediaId: String, modelId: String, encryptedBlobB64: String, ivB64: String, updatedAt: String = "") {
        self.mediaId = mediaId
        self.modelId = modelId
        self.encryptedBlobB64 = encryptedBlobB64
        self.ivB64 = ivB64
        self.updatedAt = updatedAt
    }
}

public struct DecryptedSearchPayload: Codable, Equatable, Sendable {
    public let v: Int
    public let model: String
    public let vecB64: String?
    public let ocr: String?

    public init(v: Int = 1, model: String, vecB64: String? = nil, ocr: String? = nil) {
        self.v = v
        self.model = model
        self.vecB64 = vecB64
        self.ocr = ocr
    }
}

public struct SearchIndexBatchResponse: Codable, Sendable {
    public let ok: Bool
    public let upserted: Int
    public let updatedAt: String
}

public struct SearchIndexSyncResponse: Codable, Sendable {
    public let entries: [EncryptedSearchIndexEntry]
    public let serverTime: String
    public let hasMore: Bool
}

public struct PeopleSyncResponse: Codable, Sendable {
    public let synced: Bool
    public let encryptedBlobB64: String?
    public let ivB64: String?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case synced, encryptedBlobB64, ivB64, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        synced = try c.decodeIfPresent(Bool.self, forKey: .synced) ?? false
        encryptedBlobB64 = try c.decodeIfPresent(String.self, forKey: .encryptedBlobB64)
        ivB64 = try c.decodeIfPresent(String.self, forKey: .ivB64)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

public struct PeopleSyncPutResponse: Codable, Sendable {
    public let ok: Bool
    public let updatedAt: String
}

public struct CloudSubscriptionPlan: Codable, Equatable, Sendable, Identifiable {
    public let tier: String
    public let name: String
    public let tagline: String
    public let quotaBytes: Int64
    public let quotaLabel: String
    public let monthlyPriceUsd: Double
    public let yearlyPriceUsd: Double
    public let highlights: [String]
    public let recommended: Bool

    public var id: String { tier }

    enum CodingKeys: String, CodingKey {
        case tier, name, tagline, quotaBytes, quotaLabel, monthlyPriceUsd, yearlyPriceUsd, highlights, recommended
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tier = try c.decode(String.self, forKey: .tier)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? tier
        tagline = try c.decodeIfPresent(String.self, forKey: .tagline) ?? ""
        quotaBytes = try c.decodeIfPresent(Int64.self, forKey: .quotaBytes) ?? 0
        quotaLabel = try c.decodeIfPresent(String.self, forKey: .quotaLabel) ?? ""
        monthlyPriceUsd = try c.decodeIfPresent(Double.self, forKey: .monthlyPriceUsd) ?? 0
        yearlyPriceUsd = try c.decodeIfPresent(Double.self, forKey: .yearlyPriceUsd) ?? 0
        highlights = try c.decodeIfPresent([String].self, forKey: .highlights) ?? []
        recommended = try c.decodeIfPresent(Bool.self, forKey: .recommended) ?? false
    }
}

public struct SetupStatusResponse: Codable, Equatable, Sendable {
    public let needsSetup: Bool
    public let allowRegistration: Bool
    public let cloudMode: Bool
    public let oauthProviders: [String]
    public let appleServiceId: String?
    public let googleClientId: String?
    public let googleIosClientId: String?
    public let freeQuotaBytes: Int64
    public let defaultUserQuotaBytes: Int64
    public let requireEncryption: Bool
    public let plans: [CloudSubscriptionPlan]

    public var effectiveFreeQuotaBytes: Int64 {
        defaultUserQuotaBytes > 0 ? defaultUserQuotaBytes : freeQuotaBytes
    }

    public func freeQuotaSubtitle() -> String {
        let bytes = effectiveFreeQuotaBytes
        guard bytes > 0 else { return "Includes free encrypted storage" }
        return "Includes \(Self.formatCompactQuota(bytes)) free encrypted storage"
    }

    public static func formatCompactQuota(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "Unlimited" }
        let tb: Double = 1024.0 * 1024.0 * 1024.0 * 1024.0
        let gb: Double = 1024.0 * 1024.0 * 1024.0
        let mb: Double = 1024.0 * 1024.0
        let d = Double(bytes)
        if d >= tb {
            return formatOneDecimal(d / tb, unit: "TB")
        }
        if d >= gb {
            return formatOneDecimal(d / gb, unit: "GB")
        }
        return "\(max(1, Int((d / mb).rounded()))) MB"
    }

    private static func formatOneDecimal(_ value: Double, unit: String) -> String {
        let rounded = (value * 10.0).rounded() / 10.0
        if rounded == Double(Int64(rounded)) {
            return "\(Int64(rounded)) \(unit)"
        }
        return "\(rounded) \(unit)"
    }

    enum CodingKeys: String, CodingKey {
        case needsSetup, allowRegistration, cloudMode, oauthProviders, appleServiceId, googleClientId, googleIosClientId, freeQuotaBytes, defaultUserQuotaBytes, requireEncryption, plans
    }

    public init(
        needsSetup: Bool,
        allowRegistration: Bool,
        cloudMode: Bool = false,
        oauthProviders: [String] = [],
        appleServiceId: String? = nil,
        googleClientId: String? = nil,
        googleIosClientId: String? = nil,
        freeQuotaBytes: Int64 = 0,
        defaultUserQuotaBytes: Int64 = 0,
        requireEncryption: Bool = true,
        plans: [CloudSubscriptionPlan] = []
    ) {
        self.needsSetup = needsSetup
        self.allowRegistration = allowRegistration
        self.cloudMode = cloudMode
        self.oauthProviders = oauthProviders
        self.appleServiceId = appleServiceId
        self.googleClientId = googleClientId
        self.googleIosClientId = googleIosClientId
        self.freeQuotaBytes = freeQuotaBytes
        self.defaultUserQuotaBytes = defaultUserQuotaBytes
        self.requireEncryption = requireEncryption
        self.plans = plans
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        needsSetup = try c.decode(Bool.self, forKey: .needsSetup)
        allowRegistration = try c.decode(Bool.self, forKey: .allowRegistration)
        cloudMode = try c.decodeIfPresent(Bool.self, forKey: .cloudMode) ?? false
        oauthProviders = try c.decodeIfPresent([String].self, forKey: .oauthProviders) ?? []
        appleServiceId = try c.decodeIfPresent(String.self, forKey: .appleServiceId)
        googleClientId = try c.decodeIfPresent(String.self, forKey: .googleClientId)
        googleIosClientId = try c.decodeIfPresent(String.self, forKey: .googleIosClientId)
        freeQuotaBytes = try c.decodeIfPresent(Int64.self, forKey: .freeQuotaBytes) ?? 0
        defaultUserQuotaBytes = try c.decodeIfPresent(Int64.self, forKey: .defaultUserQuotaBytes) ?? 0
        requireEncryption = try c.decodeIfPresent(Bool.self, forKey: .requireEncryption) ?? true
        plans = try c.decodeIfPresent([CloudSubscriptionPlan].self, forKey: .plans) ?? []
    }
}

public struct OAuthAuthResponse: Codable, Equatable, Sendable {
    public let user: UserProfile
    public let isNewUser: Bool

    enum CodingKeys: String, CodingKey { case user, isNewUser }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        user = try c.decode(UserProfile.self, forKey: .user)
        isNewUser = try c.decodeIfPresent(Bool.self, forKey: .isNewUser) ?? false
    }
}

public struct AppleVerifyPurchaseResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let tier: String
    public let quotaBytes: Int64
    public let user: UserProfile?

    enum CodingKeys: String, CodingKey { case ok, tier, quotaBytes, user }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        tier = try c.decodeIfPresent(String.self, forKey: .tier) ?? "free"
        quotaBytes = try c.decodeIfPresent(Int64.self, forKey: .quotaBytes) ?? 0
        user = try c.decodeIfPresent(UserProfile.self, forKey: .user)
    }
}

public struct HealthResponse: Codable, Equatable, Sendable {
    public let status: String
    public let driver: String
    public let pendingSyncCount: Int
    public let failedSyncCount: Int

    enum CodingKeys: String, CodingKey { case status, driver, pendingSyncCount, failedSyncCount }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decode(String.self, forKey: .status)
        driver = try c.decodeIfPresent(String.self, forKey: .driver) ?? "filesystem"
        pendingSyncCount = try c.decodeIfPresent(Int.self, forKey: .pendingSyncCount) ?? 0
        failedSyncCount = try c.decodeIfPresent(Int.self, forKey: .failedSyncCount) ?? 0
    }
}

// MARK: - Envelope & Job Responses

public struct UserResponse: Codable, Sendable { public let user: UserProfile }
public struct VaultBundleResponse: Codable, Sendable { public let bundle: VaultKeyBundle? }
public struct MediaItemResponse: Codable, Sendable { public let item: MediaItem }

public struct AlbumsResponse: Codable, Sendable {
    public let albums: [AlbumSummary]
    public let sharedAlbums: [AlbumSummary]
    enum CodingKeys: String, CodingKey { case albums, sharedAlbums }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albums = try c.decodeIfPresent([AlbumSummary].self, forKey: .albums) ?? []
        sharedAlbums = try c.decodeIfPresent([AlbumSummary].self, forKey: .sharedAlbums) ?? []
    }
}

public struct AlbumResponse: Codable, Sendable { public let album: AlbumSummary }

public struct AddAlbumItemsResponse: Codable, Sendable {
    public let ok: Bool
    public let added: Int
    public let addedIds: [String]?
    public let album: AlbumSummary

    enum CodingKeys: String, CodingKey { case ok, added, addedIds, album }

    public init(ok: Bool = true, added: Int, addedIds: [String]? = nil, album: AlbumSummary) {
        self.ok = ok
        self.added = added
        self.addedIds = addedIds
        self.album = album
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        added = try c.decodeIfPresent(Int.self, forKey: .added) ?? 0
        addedIds = try c.decodeIfPresent([String].self, forKey: .addedIds)
        album = try c.decode(AlbumSummary.self, forKey: .album)
    }
}

public enum AlbumAddFeedbackFormatter {
    public struct SelectedItem: Sendable {
        public let id: String
        public let mediaType: String // "photo" | "video"
        public let alreadyInAlbumLocally: Bool

        public init(id: String, mediaType: String, alreadyInAlbumLocally: Bool) {
            self.id = id
            self.mediaType = mediaType
            self.alreadyInAlbumLocally = alreadyInAlbumLocally
        }
    }

    /// Formats a concise add-to-album toast naming only the photos/videos that were actually added
    /// and reporting how many duplicates were already in the album.
    public static func format(
        albumName: String?,
        selectedItems: [SelectedItem],
        totalRequested: Int,
        serverAdded: Int,
        serverAddedIds: [String]? = nil
    ) -> String {
        let total = max(totalRequested, selectedItems.count)
        let addedCount = max(0, min(total, serverAdded))
        let duplicateCount = max(0, total - addedCount)
        let trimmedName = albumName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetLabel = trimmedName.isEmpty ? "album" : "\"\(trimmedName)\""

        if addedCount == 0 {
            if duplicateCount <= 1 {
                return "Already in \(targetLabel)"
            }
            return "\(duplicateCount) already in \(targetLabel)"
        }

        var addedPhotos = 0
        var addedVideos = 0

        if let ids = serverAddedIds, ids.count == addedCount {
            let idSet = Set(ids)
            let matched = selectedItems.filter { idSet.contains($0.id) }
            if matched.count == addedCount {
                addedPhotos = matched.filter { $0.mediaType != "video" }.count
                addedVideos = matched.filter { $0.mediaType == "video" }.count
            }
        } else if addedCount == total && selectedItems.count == total {
            addedPhotos = selectedItems.filter { $0.mediaType != "video" }.count
            addedVideos = selectedItems.filter { $0.mediaType == "video" }.count
        } else {
            let localNew = selectedItems.filter { !$0.alreadyInAlbumLocally }
            if localNew.count == addedCount {
                addedPhotos = localNew.filter { $0.mediaType != "video" }.count
                addedVideos = localNew.filter { $0.mediaType == "video" }.count
            } else if !selectedItems.isEmpty && selectedItems.allSatisfy({ $0.mediaType != "video" }) {
                addedPhotos = addedCount
            } else if !selectedItems.isEmpty && selectedItems.allSatisfy({ $0.mediaType == "video" }) {
                addedVideos = addedCount
            }
        }

        let addedSummary: String
        if addedPhotos > 0 && addedVideos > 0 {
            let pLabel = addedPhotos == 1 ? "photo" : "photos"
            let vLabel = addedVideos == 1 ? "video" : "videos"
            addedSummary = "\(addedPhotos) \(pLabel) and \(addedVideos) \(vLabel)"
        } else if addedPhotos > 0 {
            addedSummary = "\(addedPhotos) \(addedPhotos == 1 ? "photo" : "photos")"
        } else if addedVideos > 0 {
            addedSummary = "\(addedVideos) \(addedVideos == 1 ? "video" : "videos")"
        } else {
            addedSummary = "\(addedCount) \(addedCount == 1 ? "item" : "items")"
        }

        if duplicateCount > 0 {
            return "Added \(addedSummary) to \(targetLabel) (\(duplicateCount) already in album)"
        }
        return "Added \(addedSummary) to \(targetLabel)"
    }
}
public struct OkResponse: Codable, Sendable {
    public let ok: Bool
    enum CodingKeys: String, CodingKey { case ok }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
    }
}
public struct DeleteMediaResponse: Codable, Sendable { public let ok: Bool; public let permanent: Bool }
public struct BulkActionResponse: Codable, Sendable { public let ok: Bool; public let affected: Int }
public struct EmptyTrashResponse: Codable, Sendable { public let ok: Bool; public let deleted: Int }

public struct EmptyTrashJobStatus: Codable, Equatable, Sendable {
    public let jobId: String
    public let status: String // "running" | "completed" | "failed"
    public let total: Int
    public let deleted: Int
    public let failed: Int
    public let totalBytes: Int64
    public let freedBytes: Int64
    public let currentItemName: String?
    public let error: String?
    public let startedAt: String
    public let completedAt: String?

    public var isRunning: Bool { status == "running" }
    public var doneCount: Int { deleted + failed }
    public var progressPct: Int {
        total > 0 ? min(100, max(0, (doneCount * 100) / total)) : 100
    }

    enum CodingKeys: String, CodingKey {
        case jobId, status, total, deleted, failed, totalBytes, freedBytes
        case currentItemName, error, startedAt, completedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobId = try c.decode(String.self, forKey: .jobId)
        status = try c.decode(String.self, forKey: .status)
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        deleted = try c.decodeIfPresent(Int.self, forKey: .deleted) ?? 0
        failed = try c.decodeIfPresent(Int.self, forKey: .failed) ?? 0
        totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
        freedBytes = try c.decodeIfPresent(Int64.self, forKey: .freedBytes) ?? 0
        currentItemName = try c.decodeIfPresent(String.self, forKey: .currentItemName)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        startedAt = try c.decodeIfPresent(String.self, forKey: .startedAt) ?? ""
        completedAt = try c.decodeIfPresent(String.self, forKey: .completedAt)
    }
}

public struct StartEmptyTrashResponse: Codable, Sendable { public let ok: Bool; public let job: EmptyTrashJobStatus }
public struct EmptyTrashStatusResponse: Codable, Sendable { public let job: EmptyTrashJobStatus? }
public struct AdminOverviewResponse: Codable, Sendable { public let overview: AdminOverview }
public struct AdminRevokeSessionsResponse: Codable, Sendable { public let ok: Bool; public let revoked: Int }
public struct AdminUsersResponse: Codable, Sendable { public let users: [AdminUserSummary] }
public struct AdminUserResponse: Codable, Sendable { public let user: AdminUserSummary }
public struct AdminStorageResponse: Codable, Sendable { public let storage: StorageHealthInfo }
public struct AdminRetrySyncResponse: Codable, Sendable { public let ok: Bool; public let queued: Int }
public struct AdminSettingsResponse: Codable, Sendable { public let settings: SystemSettings }

public struct ApiErrorBody: Codable, Sendable {
    public let error: String?
    public let code: String?
    public let expectedOffset: Int64?
}

// MARK: - Shared Album Comments, Replies, Reactions & Notifications

public struct AlbumCommentReaction: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let emoji: String
    public let count: Int
    public let userIds: [String]
    public let reactedByMe: Bool
    public var id: String { emoji }

    public init(emoji: String, count: Int, userIds: [String] = [], reactedByMe: Bool = false) {
        self.emoji = emoji
        self.count = count
        self.userIds = userIds
        self.reactedByMe = reactedByMe
    }

    enum CodingKeys: String, CodingKey { case emoji, count, userIds, reactedByMe }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = try c.decode(String.self, forKey: .emoji)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        userIds = try c.decodeIfPresent([String].self, forKey: .userIds) ?? []
        reactedByMe = try c.decodeIfPresent(Bool.self, forKey: .reactedByMe) ?? false
    }
}

public struct AlbumComment: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let albumId: String
    public let userId: String
    public let username: String
    public let displayName: String
    public let hasAvatar: Bool
    public let avatarUpdatedAt: String?
    public let body: String
    public let parentId: String?
    public let replyToDisplayName: String?
    public let replyToBody: String?
    public let mediaId: String?
    public let mediaIsEncrypted: Bool
    public let reactions: [AlbumCommentReaction]
    public let createdAt: String
    public let updatedAt: String?

    public init(
        id: String,
        albumId: String,
        userId: String,
        username: String,
        displayName: String,
        hasAvatar: Bool = false,
        avatarUpdatedAt: String? = nil,
        body: String,
        parentId: String? = nil,
        replyToDisplayName: String? = nil,
        replyToBody: String? = nil,
        mediaId: String? = nil,
        mediaIsEncrypted: Bool = false,
        reactions: [AlbumCommentReaction] = [],
        createdAt: String = "",
        updatedAt: String? = nil
    ) {
        self.id = id; self.albumId = albumId; self.userId = userId; self.username = username
        self.displayName = displayName; self.hasAvatar = hasAvatar; self.avatarUpdatedAt = avatarUpdatedAt
        self.body = body; self.parentId = parentId; self.replyToDisplayName = replyToDisplayName
        self.replyToBody = replyToBody; self.mediaId = mediaId; self.mediaIsEncrypted = mediaIsEncrypted
        self.reactions = reactions; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, albumId, userId, username, displayName, hasAvatar, avatarUpdatedAt
        case body, parentId, replyToDisplayName, replyToBody, mediaId, mediaIsEncrypted
        case reactions, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId) ?? ""
        userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? username
        hasAvatar = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        avatarUpdatedAt = try c.decodeIfPresent(String.self, forKey: .avatarUpdatedAt)
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        replyToDisplayName = try c.decodeIfPresent(String.self, forKey: .replyToDisplayName)
        replyToBody = try c.decodeIfPresent(String.self, forKey: .replyToBody)
        mediaId = try c.decodeIfPresent(String.self, forKey: .mediaId)
        mediaIsEncrypted = try c.decodeIfPresent(Bool.self, forKey: .mediaIsEncrypted) ?? false
        reactions = try c.decodeIfPresent([AlbumCommentReaction].self, forKey: .reactions) ?? []
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

/// How far another album member has received / seen the conversation (server timestamps, v0.1.12+).
public struct AlbumChatReceipt: Codable, Equatable, Sendable {
    public let userId: String
    public let displayName: String
    public let deliveredAt: String?
    public let readAt: String?

    enum CodingKeys: String, CodingKey { case userId, displayName, deliveredAt, readAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        deliveredAt = try c.decodeIfPresent(String.self, forKey: .deliveredAt)
        readAt = try c.decodeIfPresent(String.self, forKey: .readAt)
    }
}

public struct AlbumCommentsResponse: Codable, Sendable {
    public let comments: [AlbumComment]
    public let unreadCount: Int
    /// Receipts of the other album members (empty on older servers).
    public let receipts: [AlbumChatReceipt]

    enum CodingKeys: String, CodingKey { case comments, unreadCount, receipts }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        comments = try c.decodeIfPresent([AlbumComment].self, forKey: .comments) ?? []
        unreadCount = try c.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
        receipts = try c.decodeIfPresent([AlbumChatReceipt].self, forKey: .receipts) ?? []
    }
}

public struct AlbumCommentResponse: Codable, Sendable {
    public let comment: AlbumComment
}

public struct AlbumActivityNotification: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let type: String // "album_comment" | "album_reply" | "album_reaction"
    public let albumId: String
    public let albumName: String
    public let commentId: String?
    public let mediaId: String?
    public let actorUserId: String
    public let actorDisplayName: String
    public let messagePreview: String
    public let isRead: Bool
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, type, albumId, albumName, commentId, mediaId
        case actorUserId, actorDisplayName, messagePreview, isRead, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "album_comment"
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId) ?? ""
        albumName = try c.decodeIfPresent(String.self, forKey: .albumName) ?? "Shared Album"
        commentId = try c.decodeIfPresent(String.self, forKey: .commentId)
        mediaId = try c.decodeIfPresent(String.self, forKey: .mediaId)
        actorUserId = try c.decodeIfPresent(String.self, forKey: .actorUserId) ?? ""
        actorDisplayName = try c.decodeIfPresent(String.self, forKey: .actorDisplayName) ?? "Member"
        messagePreview = try c.decodeIfPresent(String.self, forKey: .messagePreview) ?? ""
        isRead = try c.decodeIfPresent(Bool.self, forKey: .isRead) ?? false
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
}

public struct NotificationsResponse: Codable, Sendable {
    public let notifications: [AlbumActivityNotification]
    public let unreadCount: Int

    enum CodingKeys: String, CodingKey { case notifications, unreadCount }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notifications = try c.decodeIfPresent([AlbumActivityNotification].self, forKey: .notifications) ?? []
        unreadCount = try c.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
    }
}

/// Response of `POST /api/notifications/test` (server v0.1.11+).
public struct TestNotificationResponse: Decodable, Sendable {
    public let ok: Bool
    public let liveConnections: Int
    public let delivered: Bool

    enum CodingKeys: String, CodingKey { case ok, liveConnections, delivered }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        liveConnections = try c.decodeIfPresent(Int.self, forKey: .liveConnections) ?? 0
        delivered = try c.decodeIfPresent(Bool.self, forKey: .delivered) ?? false
    }
}

public struct RealtimeServerEvent: Decodable, Sendable {
    public let type: String
    public let albumId: String?
    public let comment: AlbumComment?
    public let commentId: String?
    public let notification: AlbumActivityNotification?
    // typing
    public let userId: String?
    public let displayName: String?
    public let typing: Bool?
    // chat_receipt
    public let receipt: AlbumChatReceipt?

    enum CodingKeys: String, CodingKey {
        case type, albumId, comment, commentId, notification, userId, displayName, typing, receipt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId)
        comment = try c.decodeIfPresent(AlbumComment.self, forKey: .comment)
        commentId = try c.decodeIfPresent(String.self, forKey: .commentId)
        notification = try c.decodeIfPresent(AlbumActivityNotification.self, forKey: .notification)
        userId = try c.decodeIfPresent(String.self, forKey: .userId)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        typing = try c.decodeIfPresent(Bool.self, forKey: .typing)
        receipt = try c.decodeIfPresent(AlbumChatReceipt.self, forKey: .receipt)
    }
}
