//! `lanvault-core`: shared domain primitives, cryptography, FastCDC chunking,
//! SQLite WAL persistence, mDNS+UDP discovery, and wire protocol frames.

use serde::{Deserialize, Serialize};

pub mod chunker;
pub mod crypto;
pub mod db;
pub mod db_v2;
pub mod debug_telemetry;
pub mod discovery;
pub mod error;
pub mod path_norm;
pub mod protocol;
pub mod woff2;

pub use blake3::Hasher as Blake3Hasher;

pub const MAX_TRANSFER_FILE_BYTES: u64 = 16 * 1024 * 1024 * 1024;
pub const TRANSFER_IDLE_TIMEOUT_SECS: i64 = 86_400;
pub const TRANSFER_STAGING_RESET: &str = "transfer_staging_reset";

pub use chunker::{
    blake3_hash, blake3_hash_reader, chunk_bytes, chunk_stream, compress_zstd, decompress_zstd,
    is_incompressible_extension, pack_chunk, pack_chunk_adaptive_with_context,
    pack_chunk_with_context, unpack_chunk, unpack_chunk_with_compression, ChunkCompression,
    ChunkDescriptor, ChunkParams, PackedChunk, CHUNK_AVG_SIZE, CHUNK_MAX_SIZE, CHUNK_MIN_SIZE,
    DEFAULT_ZSTD_LEVEL,
};
pub use crypto::{
    compute_pin_mac, constant_time_eq, decrypt_aead, encrypt_aead, encrypt_aead_deterministic,
    public_key_fingerprint, verify_ed25519, verify_pin_mac, ChunkSealContext, DeviceIdentity,
    SessionKeyExchange, SymmetricKey,
};
pub use db::{
    ChunkRecord, Database, LocalFileStateRecord, PoolMode, RetentionTier, ScrubStatus,
    SnapshotRecord, SyncRuleRecord, TransferHistoryRecord, TransferSessionRecord, TrustedPeer,
    VaultRecord, VaultVolumeRecord, VolumeRole, WalCheckpointReport,
};
pub use db_v2::{
    CatalogEntryRecord, CatalogVersionRecord, DeviceGroupMemberRecord, DeviceGroupRecord,
    GroupSyncRuleRecord, MessageOutboxRecord, MessageOutboxTargetRecord, MirrorJournalRecord,
    MirrorRootRegistration, RuleTargetBindingRecord, SyncLeaseRecord, SyncOperationRecord,
};
pub use debug_telemetry::{
    clear_debug_logs, configure_debug_log_file, get_debug_log_path, get_debug_logs,
    install_rust_panic_hook, is_debug_enabled, record_debug, record_event_always,
    record_frontend_log, set_debug_mode, DebugLogEntry, ProbeGuard,
};
pub use discovery::{
    DiscoveredPeerInfo, DiscoveryAnnouncement, DiscoveryBrowser, MdnsRegistrar, MDNS_SERVICE_TYPE,
    UDP_FALLBACK_PORT,
};
pub use error::{LanVaultError, Result};
pub use path_norm::{
    case_fold_key, detect_path_collisions, detect_rule_topology_conflicts,
    normalize_canonical_path, PathCollision, PathCollisionKind, RuleTopologySpec,
};
pub use protocol::{
    pairing_identity_message, pairing_response_message, session_renew_message,
    CatalogCommitRequest, CatalogCommitResponse, CatalogDeltaKind, CatalogDeltaOp,
    ChunkBatchCheckRequest, ChunkBatchCheckResponse, ClipboardKind, MessageSendResponseV2,
    MessageTargetAck, MirrorPreviewReport, ProtocolCapabilities, SyncRuleMode, CLIPBOARD_AAD,
};
pub use woff2::decode_woff2_to_sfnt;

/// Strips Windows `\\?\` or `\\?\UNC\` extended-length path prefixes consistently across crates.
pub fn strip_windows_verbatim(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed
        .strip_prefix(r"\\?\UNC\")
        .or_else(|| trimmed.strip_prefix(r"\\?\unc\"))
    {
        format!(r"\\{rest}")
    } else if let Some(rest) = trimmed.strip_prefix(r"\\?\") {
        rest.to_string()
    } else {
        trimmed.to_string()
    }
}

/// Computes the canonical snapshot tree hash from `(rel_path, blake3_hex)` pairs sorted by `rel_path`.
pub fn compute_canonical_tree_hash(entries: &[(&str, &str)]) -> [u8; 32] {
    let mut sorted = entries.to_vec();
    sorted.sort_unstable_by(|a, b| a.0.cmp(b.0));
    let mut hasher = blake3::Hasher::new();
    for (rel_path, file_hash_hex) in sorted {
        hasher.update(&(rel_path.len() as u64).to_le_bytes());
        hasher.update(rel_path.as_bytes());
        hasher.update(&(file_hash_hex.len() as u64).to_le_bytes());
        hasher.update(file_hash_hex.as_bytes());
    }
    *hasher.finalize().as_bytes()
}

/// 统一软件三态运行模式：`client_only`（仅客户端）、`server_only`（仅服务端）、`dual`（双端模式）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RoleMode {
    ClientOnly,
    ServerOnly,
    #[default]
    Dual,
}

impl RoleMode {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::ClientOnly => "client_only",
            Self::ServerOnly => "server_only",
            Self::Dual => "dual",
        }
    }
}

impl std::fmt::Display for RoleMode {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.as_str())
    }
}

/// 仅在外部输入边界解析并校验三态运行模式字符串。
pub fn parse_role_mode(raw: &str) -> Result<RoleMode> {
    match raw.trim() {
        "client_only" => Ok(RoleMode::ClientOnly),
        "server_only" => Ok(RoleMode::ServerOnly),
        "dual" => Ok(RoleMode::Dual),
        other => Err(LanVaultError::InvalidInput(format!(
            "unsupported role_mode `{other}`: expected `client_only`, `server_only`, or `dual`"
        ))),
    }
}

#[cfg(test)]
mod tests {
    use super::{parse_role_mode, RoleMode};

    #[test]
    fn parse_role_mode_accepts_valid_snake_case_values() {
        assert_eq!(
            parse_role_mode("client_only").unwrap(),
            RoleMode::ClientOnly
        );
        assert_eq!(
            parse_role_mode("server_only").unwrap(),
            RoleMode::ServerOnly
        );
        assert_eq!(parse_role_mode("dual").unwrap(), RoleMode::Dual);
        assert_eq!(parse_role_mode("  dual  ").unwrap(), RoleMode::Dual);
    }

    #[test]
    fn parse_role_mode_rejects_invalid_values() {
        assert!(parse_role_mode("").is_err());
        assert!(parse_role_mode("hybrid").is_err());
        assert!(parse_role_mode("Dual").is_err());
    }

    #[test]
    fn role_mode_serde_roundtrip() {
        assert_eq!(
            serde_json::to_string(&RoleMode::ClientOnly).unwrap(),
            "\"client_only\""
        );
        assert_eq!(
            serde_json::from_str::<RoleMode>("\"server_only\"").unwrap(),
            RoleMode::ServerOnly
        );
        assert_eq!(RoleMode::default(), RoleMode::Dual);
    }
}
