//! One explicitly selected directory per inbound pairing. There is no remote
//! grant, absolute path, delete or rename operation in this protocol.
use super::*;
use lanvault_core::{blake3_hash_reader, normalize_canonical_path};
use std::collections::BTreeMap;
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::Path as FsPath;

pub const PART: usize = 2 * 1024 * 1024;
const PRIVATE: &str = ".everyonenas-sync";
const MAX_FILES: usize = 20000;
pub fn key(peer: &str) -> String {
    format!("folder-grant-v1:{peer}")
}
fn invalid() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidInput,
        "目录、版本或文件内容已变化，请重新检查同步目录",
    )
}
#[derive(Clone, Serialize, Deserialize, Debug, PartialEq, Eq)]
pub struct Item {
    pub hash: String,
    pub size: u64,
}
pub type Index = BTreeMap<String, Item>;
#[derive(Serialize, Deserialize)]
pub struct Listing {
    pub grant: String,
    pub files: Index,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Root {
    pub path: PathBuf,
    identity: String,
}
#[derive(Serialize, Deserialize)]
pub struct Grant {
    pub id: String,
    pub root: Root,
    pub paired_at: i64,
    pub fingerprint: String,
}

fn regular(path: &FsPath) -> io::Result<fs::Metadata> {
    let meta = fs::symlink_metadata(path)?;
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if meta.file_attributes() & 0x400 != 0 {
            return Err(invalid());
        }
    }
    if meta.is_symlink() || !(meta.is_dir() || meta.is_file()) {
        return Err(invalid());
    }
    Ok(meta)
}
fn identity(m: &fs::Metadata) -> io::Result<String> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        Ok(format!("{}-{}", m.dev(), m.ino()))
    }
    #[cfg(not(unix))]
    {
        Ok(format!("{:?}", m.created()?))
    }
}
fn digest(path: &FsPath) -> io::Result<Item> {
    let m = regular(path)?;
    if !m.is_file() || m.len() > MAX_TRANSFER_FILE_BYTES {
        return Err(invalid());
    }
    let hash = hex::encode(
        blake3_hash_reader(&mut io::BufReader::new(File::open(path)?)).map_err(io::Error::other)?,
    );
    let after = regular(path)?;
    if m.len() != after.len() || m.modified()? != after.modified()? {
        return Err(invalid());
    }
    Ok(Item {
        hash,
        size: m.len(),
    })
}
fn checked_rel(s: &str) -> io::Result<()> {
    if s.len() > 1024
        || s.split('/').any(|part| part.eq_ignore_ascii_case(PRIVATE))
        || normalize_canonical_path(s).map_err(|_| invalid())? != s
    {
        return Err(invalid());
    }
    Ok(())
}
impl Root {
    pub fn open(path: &FsPath) -> io::Result<Self> {
        if !path.is_absolute() || !regular(path)?.is_dir() {
            return Err(invalid());
        }
        let path = path.canonicalize()?;
        if path.parent().is_none() {
            return Err(invalid());
        }
        Ok(Self {
            identity: identity(&regular(&path)?)?,
            path,
        })
    }
    fn check(&self) -> io::Result<()> {
        let meta = regular(&self.path)?;
        if !meta.is_dir()
            || identity(&meta)? != self.identity
            || self.path.canonicalize()? != self.path
        {
            return Err(invalid());
        }
        Ok(())
    }
    fn resolve(&self, rel: &str, create: bool) -> io::Result<PathBuf> {
        self.check()?;
        checked_rel(rel)?;
        let mut path = self.path.clone();
        let mut parts = rel.split('/').peekable();
        while let Some(part) = parts.next() {
            path.push(part);
            let dir = parts.peek().is_some();
            match regular(&path) {
                Ok(m) if m.is_dir() == dir => {}
                Err(e) if create && e.kind() == io::ErrorKind::NotFound => {
                    if dir {
                        fs::create_dir(&path)?;
                    }
                }
                _ => return Err(invalid()),
            }
        }
        if !path
            .parent()
            .ok_or_else(invalid)?
            .canonicalize()?
            .starts_with(&self.path)
        {
            return Err(invalid());
        }
        Ok(path)
    }
    pub fn index(&self) -> io::Result<Index> {
        self.check()?;
        let mut dirs = vec![self.path.clone()];
        let mut result = Index::new();
        let mut count = 0;
        while let Some(dir) = dirs.pop() {
            regular(&dir)?;
            for entry in fs::read_dir(dir)? {
                let entry = entry?;
                let path = entry.path();
                if entry.file_name().eq_ignore_ascii_case(PRIVATE) {
                    continue;
                }
                let meta = regular(&path)?;
                let rel = path
                    .strip_prefix(&self.path)
                    .map_err(|_| invalid())?
                    .to_str()
                    .ok_or_else(invalid)?
                    .replace(std::path::MAIN_SEPARATOR, "/");
                checked_rel(&rel)?;
                count += 1;
                if count > MAX_FILES {
                    return Err(invalid());
                }
                if meta.is_dir() {
                    dirs.push(path)
                } else {
                    result.insert(rel, digest(&path)?);
                }
            }
        }
        Ok(result)
    }

    pub fn read(&self, cmd: &RequestPart) -> io::Result<Vec<u8>> {
        let len = cmd.len()?;
        let path = self.resolve(&cmd.path, false)?;
        let mut file = File::open(path)?;
        if file.metadata()?.len() != cmd.size {
            return Err(invalid());
        }
        file.seek(SeekFrom::Start(cmd.offset))?;
        let mut bytes = vec![0; len];
        file.read_exact(&mut bytes)?;
        Ok(bytes)
    }
    pub fn write(&self, cmd: &RequestPart, data: &[u8]) -> io::Result<()> {
        if cmd.len()? != data.len() {
            return Err(invalid());
        }
        let target = self.resolve(&cmd.path, true)?;
        let private = self.path.join(PRIVATE);
        if !private.try_exists()? {
            fs::create_dir(&private)?
        }
        if !regular(&private)?.is_dir()
            || private.canonicalize()?.parent() != Some(self.path.as_path())
        {
            return Err(invalid());
        }
        let name = hex::encode(blake3_hash(
            format!("{}\0{}", cmd.grant, cmd.path).as_bytes(),
        ));
        let staged = private.join(format!("{name}.part"));
        let mut file = if cmd.offset == 0 {
            if staged.try_exists()? {
                if !regular(&staged)?.is_file() {
                    return Err(invalid());
                }
                fs::remove_file(&staged)?;
            }
            File::create_new(&staged)?
        } else {
            if regular(&staged)?.len() != cmd.offset {
                return Err(invalid());
            }
            fs::OpenOptions::new().append(true).open(&staged)?
        };
        file.write_all(data)?;
        if cmd.offset + data.len() as u64 != cmd.size {
            return Ok(());
        }
        file.sync_all()?;
        drop(file);
        if digest(&staged)?.hash != cmd.hash {
            return Err(invalid());
        }
        let live = self.resolve(&cmd.path, true)?;
        if live != target {
            return Err(invalid());
        }
        if cmd.previous.is_empty() {
            // Atomic create without overwriting a file that appeared after the scan.
            fs::hard_link(&staged, &target)?;
            fs::remove_file(staged)?;
        } else {
            if digest(&target)?.hash != cmd.previous {
                return Err(invalid());
            }
            let history = private.join(format!("{}-{}.previous", name, uuid::Uuid::new_v4()));
            fs::hard_link(&target, &history)?;
            if digest(&history)?.hash != cmd.previous {
                return Err(invalid());
            }
            fs::rename(staged, target)?;
        }
        Ok(())
    }
}

#[derive(Clone, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct RequestPart {
    pub action: String,
    pub grant: String,
    pub path: String,
    pub size: u64,
    pub offset: u64,
    pub hash: String,
    pub previous: String,
}
impl RequestPart {
    fn len(&self) -> io::Result<usize> {
        if self.size > MAX_TRANSFER_FILE_BYTES
            || self.offset > self.size
            || (self.size != 0 && self.offset == self.size)
            || self.offset % PART as u64 != 0
            || self.hash.len() != 64
            || !self.hash.bytes().all(|b| b.is_ascii_hexdigit())
        {
            return Err(invalid());
        }
        Ok((self.size - self.offset).min(PART as u64) as usize)
    }
}

pub async fn lock(state: &AppState) -> tokio::sync::OwnedRwLockWriteGuard<()> {
    transfer_lock(state, "paired_folder").write_owned().await
}
pub(super) async fn handle(
    State(state): State<Arc<AppState>>,
    ConnectInfo(conn): ConnectInfo<LanConnectionInfo>,
    Extension(session): Extension<SessionInfo>,
    Query(cmd): Query<RequestPart>,
    data: Bytes,
) -> Response {
    let Some(peer) = session.device_id else {
        return StatusCode::FORBIDDEN.into_response();
    };
    if session.is_admin || !conn.secure {
        return StatusCode::FORBIDDEN.into_response();
    }
    if let Err(r) = require_accepting_tasks(&state) {
        return r;
    }
    let Ok(_permit) = state.upload_semaphore.try_acquire() else {
        return StatusCode::TOO_MANY_REQUESTS.into_response();
    };
    let app = Arc::clone(&state);
    let lock = lock(&state).await;
    let result = tokio::task::spawn_blocking(move || -> Result<Response, StatusCode> {
        let _lock = lock;
        let _writing = ActiveChunkWriteGuard::new(Arc::clone(&app));
        let denied = StatusCode::FORBIDDEN;
        let trusted = app
            .db
            .get_trusted_peer(&peer)
            .map_err(|_| denied)?
            .filter(|p| p.revoked_at.is_none())
            .ok_or(denied)?;
        let raw = app
            .db
            .get_setting(&key(&peer))
            .map_err(|_| denied)?
            .ok_or(denied)?;
        let grant: Grant = serde_json::from_str(&raw).map_err(|_| denied)?;
        if trusted.paired_at != grant.paired_at
            || grant.fingerprint != hex::encode(trusted.ed25519_pubkey)
        {
            return Err(denied);
        }
        if cmd.action == "list" {
            let files = grant.root.index().map_err(|_| StatusCode::CONFLICT)?;
            return Ok(Json(Listing {
                grant: grant.id,
                files,
            })
            .into_response());
        }
        if grant.id != cmd.grant {
            return Err(denied);
        }
        match cmd.action.as_str() {
            "read" => Ok(grant
                .root
                .read(&cmd)
                .map_err(|_| StatusCode::CONFLICT)?
                .into_response()),
            "write" => {
                grant
                    .root
                    .write(&cmd, &data)
                    .map_err(|_| StatusCode::CONFLICT)?;
                Ok(StatusCode::NO_CONTENT.into_response())
            }
            _ => Err(StatusCode::BAD_REQUEST),
        }
    })
    .await;
    match result {
        Ok(Ok(r)) => r,
        Ok(Err(s)) => s.into_response(),
        Err(_) => StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn command(name: &str, value: &[u8]) -> RequestPart {
        RequestPart {
            path: name.into(),
            grant: "test-grant".into(),
            size: value.len() as u64,
            hash: hex::encode(blake3_hash(value)),
            ..Default::default()
        }
    }
    #[test]
    fn rejects_paths_outside_the_grant_and_hidden_staging() {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir(&dir).unwrap();
        let root = Root::open(&dir).unwrap();
        for name in [
            "../x",
            "a/../../b",
            "/root",
            "a\\b",
            "C:/windows/file",
            ".EveryoneNAS-Sync/data",
            "a/.everyonenas-sync/archive",
            "CON.txt",
        ] {
            let op = command(name, b"abc");
            assert!(root.write(&op, b"abc").is_err(), "{name}");
            assert!(root.read(&op).is_err(), "{name}");
        }
        assert!(root.index().unwrap().is_empty());
        fs::remove_dir(dir).unwrap();
    }
    #[test]
    fn rejects_wrong_hash_stale_update_and_out_of_order_write() {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir(&dir).unwrap();
        let root = Root::open(&dir).unwrap();
        let data = vec![0x35; PART + 4];
        let mut op = command("a/file", &data);
        op.offset = PART as u64;
        assert!(root.write(&op, &data[PART..]).is_err());
        op.offset = 0;
        root.write(&op, &data[..PART]).unwrap();
        assert!(!dir.join("a/file").exists());
        op.offset = PART as u64;
        assert!(root.write(&op, b"xxxx").is_err());
        assert!(!dir.join("a/file").exists());
        let initial = command("a/file", b"old");
        root.write(&initial, b"old").unwrap();
        let mut update = command("a/file", b"new");
        assert!(root.write(&update, b"new").is_err());
        update.previous = initial.hash;
        fs::write(dir.join("a/file"), b"edited").unwrap();
        assert!(root.write(&update, b"new").is_err());
        assert_eq!(fs::read(dir.join("a/file")).unwrap(), b"edited");
        update.previous = hex::encode(blake3_hash(b"edited"));
        root.write(&update, b"new").unwrap();
        assert_eq!(root.index().unwrap().len(), 1);
        assert_eq!(fs::read(dir.join("a/file")).unwrap(), b"new");
        let history = fs::read_dir(dir.join(PRIVATE))
            .unwrap()
            .next()
            .unwrap()
            .unwrap();
        assert_eq!(fs::read(history.path()).unwrap(), b"edited");
        fs::remove_dir_all(dir).unwrap();
    }
}
