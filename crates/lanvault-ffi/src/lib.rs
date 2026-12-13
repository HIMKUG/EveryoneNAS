//! `lanvault-ffi`: Flutter ↔ Rust (`flutter_rust_bridge` v2 + C-ABI + Android JNI) 桥接层。

pub mod api;
pub mod api_v2;
pub mod c_abi;
mod desktop;
#[cfg(windows)]
mod desktop_windows;
mod endpoint;
mod paired_sync;
pub mod frb_generated;
