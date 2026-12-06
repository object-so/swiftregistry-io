import RegistryCore
import Vapor

struct TransferLedgerFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any TransferLedger
}

extension Application {
    var transferLedgerFactory: (@Sendable (Request) -> any TransferLedger)? {
        get { storage[TransferLedgerFactoryKey.self] }
        set { storage[TransferLedgerFactoryKey.self] = newValue }
    }
}

private struct DownloadTransferReferenceFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any DownloadTransferReferenceStore
}

extension Application {
    var downloadTransferReferenceFactory: (@Sendable (Request) -> any DownloadTransferReferenceStore)? {
        get { storage[DownloadTransferReferenceFactoryKey.self] }
        set { storage[DownloadTransferReferenceFactoryKey.self] = newValue }
    }
}

func configureTransferLedger(_ app: Application) {
    app.transferLedgerFactory = { FluentTransferLedger(database: $0.db) }
    if Environment.get("REGISTRY_TRANSFER_CAPTURE") == "true" {
        app.downloadTransferReferenceFactory = { FluentDownloadTransferReferenceStore(database: $0.db) }
    }
}
