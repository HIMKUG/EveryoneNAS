//! One NAS per relay. The NAS opens outbound slots. Each slot is assigned once,
//! then carries the original client-to-NAS TLS stream without terminating it.
//! No destination is supplied by the client and no local HTTP socket is opened.

use std::io::{self, ErrorKind};
use std::net::{IpAddr, Ipv6Addr, SocketAddr};
use std::sync::Arc;
use std::time::Duration;

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{mpsc, Mutex, Semaphore};
use tokio::task::JoinSet;
use tokio::time::{sleep, timeout, Instant};

const HANDSHAKE: Duration = Duration::from_secs(5);
const HEARTBEAT: Duration = Duration::from_secs(20);
const SLOTS: usize = 4;
const MAX_TRANSFERS: usize = 128;
const MAX_HANDSHAKES: usize = 32;
const KEY_VAR: &str = "EVERYONENAS_RELAY_KEY";
const HOST_VAR: &str = "EVERYONENAS_RELAY_ADDR";

pub type Key = [u8; 32];
type Incoming = (TcpStream, SocketAddr);
type Queue = Arc<Mutex<mpsc::Receiver<(Instant, Incoming)>>>;

pub fn read_key() -> io::Result<Key> {
    let mut key = [0; 32];
    let error = || {
        io::Error::new(
            ErrorKind::InvalidInput,
            "EVERYONENAS_RELAY_KEY must contain 64 random hex digits",
        )
    };
    let value = std::env::var(KEY_VAR).map_err(|_| error())?;
    hex::decode_to_slice(value.trim(), &mut key).map_err(|_| error())?;
    if key == [0; 32] {
        return Err(error());
    }
    Ok(key)
}

// Domain separation prevents a registration proof being accepted as an assignment.
// Both parties contribute a fresh nonce. The relay signs the observed client address.
fn proof(key: &Key, role: &[u8], challenge: &Key, nonce: &Key, address: &[u8]) -> blake3::Hash {
    blake3::Hasher::new_keyed(key)
        .update(b"EveryoneNAS/relay/v1/")
        .update(role)
        .update(challenge)
        .update(nonce)
        .update(address)
        .finalize()
}

async fn authenticate(stream: &mut TcpStream, key: &Key) -> io::Result<(Key, Key)> {
    let challenge: Key = rand::random();
    stream.write_all(&challenge).await?;
    let mut nonce = [0; 32];
    let mut tag = [0; 32];
    stream.read_exact(&mut nonce).await?;
    stream.read_exact(&mut tag).await?;
    if proof(key, b"register", &challenge, &nonce, &[]) != tag {
        return Err(ErrorKind::PermissionDenied.into());
    }
    Ok((challenge, nonce))
}

async fn relay_slot(
    mut nas: TcpStream,
    key: Key,
    queue: Queue,
    transfers: Arc<Semaphore>,
) -> io::Result<()> {
    let (challenge, nonce) = timeout(HANDSHAKE, authenticate(&mut nas, &key)).await??;
    let _permit = transfers
        .try_acquire_owned()
        .map_err(|_| ErrorKind::WouldBlock)?;
    let (mut client, addr) = loop {
        // A disconnected NAS must not keep consuming clients after reconnecting.
        tokio::select! {
            biased;
            _ = nas.read_u8() => return Ok(()),
            next = async { queue.lock().await.recv().await } => match next {
                Some((at, pair)) if at.elapsed() < HANDSHAKE => break pair,
                Some(_) => continue,
                None => return Ok(()),
            },
            _ = sleep(HEARTBEAT) => timeout(HANDSHAKE, nas.write_u8(0)).await??,
        }
    };
    let mut header = [0; 18];
    let ip = match addr.ip() {
        IpAddr::V4(ip) => ip.to_ipv6_mapped(),
        IpAddr::V6(ip) => ip,
    };
    header[..16].copy_from_slice(&ip.octets());
    header[16..].copy_from_slice(&addr.port().to_be_bytes());
    let tag = proof(&key, b"assign", &challenge, &nonce, &header);
    timeout(HANDSHAKE, async {
        nas.write_u8(1).await?;
        nas.write_all(&header).await?;
        nas.write_all(tag.as_bytes()).await
    })
    .await??;
    tokio::io::copy_bidirectional(&mut nas, &mut client).await?;
    Ok(())
}

/// Serve one device on two distinct sockets. The control socket accepts only
/// authenticated NAS registrations. The public socket receives raw TLS clients.
pub async fn serve(control: TcpListener, public: TcpListener, key: Key) -> io::Result<()> {
    let (tx, rx) = mpsc::channel(SLOTS * 2);
    let queue = Arc::new(Mutex::new(rx));
    let transfers = Arc::new(Semaphore::new(MAX_TRANSFERS));
    let mut tasks = JoinSet::new();
    loop {
        tokio::select! {
            slot = control.accept(), if tasks.len() < MAX_TRANSFERS + MAX_HANDSHAKES => {
                let (nas, _) = slot?;
                tasks.spawn(relay_slot(nas, key, queue.clone(), transfers.clone()));
            }
            incoming = public.accept() => {
                let pair = incoming?;
                // Bound the offline backlog and shed excess load.
                let _ = tx.try_send((Instant::now(), pair));
            }
            Some(result) = tasks.join_next() => {
                if let Err(join_error) = result {
                    tracing::warn!(%join_error, "relay worker failed");
                }
            }
        }
    }
}

async fn register(endpoint: &str, key: &Key) -> io::Result<(TcpStream, Key, Key)> {
    let mut nas = TcpStream::connect(endpoint).await?;
    let mut challenge = [0; 32];
    nas.read_exact(&mut challenge).await?;
    let nonce: Key = rand::random();
    let tag = proof(key, b"register", &challenge, &nonce, &[]);
    nas.write_all(&nonce).await?;
    nas.write_all(tag.as_bytes()).await?;
    Ok((nas, challenge, nonce))
}

async fn receive(endpoint: &str, key: &Key) -> io::Result<Incoming> {
    let (mut stream, challenge, nonce) = timeout(HANDSHAKE, register(endpoint, key)).await??;
    loop {
        match timeout(HEARTBEAT * 2, stream.read_u8()).await?? {
            0 => continue,
            1 => break,
            _ => return Err(ErrorKind::InvalidData.into()),
        }
    }
    let mut header = [0; 18];
    let mut tag = [0; 32];
    timeout(HANDSHAKE, async {
        stream.read_exact(&mut header).await?;
        stream.read_exact(&mut tag).await
    })
    .await??;
    if proof(key, b"assign", &challenge, &nonce, &header) != tag {
        return Err(ErrorKind::PermissionDenied.into());
    }
    let mut octets = [0; 16];
    octets.copy_from_slice(&header[..16]);
    let ip = IpAddr::V6(Ipv6Addr::from(octets)).to_canonical();
    let port = u16::from_be_bytes([header[16], header[17]]);
    Ok((stream, SocketAddr::new(ip, port)))
}

/// Owned by the NAS listener. Dropping it cancels pending registrations.
pub struct Registrations {
    rx: mpsc::Receiver<Incoming>,
    _workers: JoinSet<()>,
}

impl Registrations {
    pub fn from_env() -> io::Result<Option<Self>> {
        let Some(value) = std::env::var_os(HOST_VAR) else {
            return Ok(None);
        };
        let endpoint = value.into_string().map_err(|_| ErrorKind::InvalidInput)?;
        let (host, port) = endpoint.rsplit_once(':').ok_or(ErrorKind::InvalidInput)?;
        if host.is_empty() || port.parse::<u16>().unwrap_or(0) == 0 {
            return Err(io::Error::new(
                ErrorKind::InvalidInput,
                "invalid EVERYONENAS_RELAY_ADDR, expected host:port",
            ));
        }
        Ok(Some(Self::connect(endpoint, read_key()?)))
    }

    pub fn connect(endpoint: String, key: Key) -> Self {
        let (tx, rx) = mpsc::channel(SLOTS);
        let mut workers = JoinSet::new();
        for i in 0..SLOTS {
            let tx = tx.clone();
            let endpoint = endpoint.clone();
            workers.spawn(async move {
                let mut delay = Duration::from_secs(1);
                loop {
                    match receive(&endpoint, &key).await {
                        Ok(pair) => {
                            if tx.send(pair).await.is_err() {
                                break;
                            }
                            delay = Duration::from_secs(1);
                        }
                        Err(error) => {
                            if i == 0 {
                                tracing::warn!(%error, "NAS relay unavailable, reconnecting");
                            }
                            sleep(delay).await;
                            delay = (delay * 2).min(Duration::from_secs(30));
                        }
                    }
                }
            });
        }
        Self {
            rx,
            _workers: workers,
        }
    }

    pub async fn accept(&mut self) -> Option<Incoming> {
        self.rx.recv().await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn wrong_registration_secret_is_rejected() {
        let control = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = control.local_addr().unwrap().to_string();
        let worker = tokio::spawn(async move {
            let (mut nas, _) = control.accept().await.unwrap();
            authenticate(&mut nas, &[1; 32]).await.unwrap_err().kind()
        });
        let _connection = register(&endpoint, &[2; 32]).await.unwrap();
        assert_eq!(worker.await.unwrap(), ErrorKind::PermissionDenied);
    }

    #[tokio::test]
    async fn forged_assignment_never_reaches_listener() {
        let control = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = control.local_addr().unwrap().to_string();
        let worker = tokio::spawn(async move {
            let (mut nas, _) = control.accept().await.unwrap();
            authenticate(&mut nas, &[1; 32]).await.unwrap();
            nas.write_u8(1).await.unwrap();
            nas.write_all(&[0; 50]).await.unwrap();
        });
        let err = receive(&endpoint, &[1; 32]).await.unwrap_err();
        assert_eq!(err.kind(), ErrorKind::PermissionDenied);
        worker.await.unwrap();
    }
}
