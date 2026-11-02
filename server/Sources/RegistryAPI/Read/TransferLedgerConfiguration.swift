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

func configureTransferLedger(_ app: Application) {
    app.transferLedgerFactory = { FluentTransferLedger(database: $0.db) }
}
