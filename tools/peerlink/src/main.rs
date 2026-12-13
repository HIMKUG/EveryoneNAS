//! One transient QUIC capability, one device TLS port. The owning UI keeps
//! stdin open for the lifetime of the session. No persisted relay credentials.
use anyhow::{bail, ensure, Context, Result};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD as B64, Engine};
use iroh::{
    endpoint::{presets, Connection},
    Endpoint, EndpointAddr, RelayMode,
};
use std::{
    io::{self, BufRead, Write},
    sync::Arc,
    time::Duration,
};
use tokio::{
    io::AsyncWriteExt,
    net::{TcpListener, TcpStream},
    sync::Semaphore,
    time::timeout,
};
const ALPN: &[u8] = b"everyonenas/tls/1";
const DIAL: Duration = Duration::from_secs(20);

fn ready(message: String) {
    println!("{message}");
    let _ = io::stdout().flush();
}

async fn forward(
    conn: Connection,
    stream: Option<TcpStream>,
    port: u16,
    secret: [u8; 32],
) -> Result<()> {
    let (mut send, mut recv, mut tcp) = if let Some(tcp) = stream {
        let (mut tx, rx) = timeout(DIAL, conn.open_bi()).await??;
        tx.write_all(&secret).await?;
        (tx, rx, tcp)
    } else {
        let (tx, mut rx) = timeout(DIAL, conn.accept_bi()).await??;
        let mut presented = [0u8; 32];
        timeout(DIAL, rx.read_exact(&mut presented)).await??;
        let diff = presented
            .iter()
            .zip(secret)
            .fold(0u8, |acc, (a, b)| acc | (a ^ b));
        ensure!(diff == 0, "untrusted invitation");
        let mut tcp = TcpStream::connect(("127.0.0.1", port)).await?;
        tcp.write_all(b"\0ENP2P1").await?;
        (tx, rx, tcp)
    };
    tcp.set_nodelay(true)?;
    let (mut read, mut write) = tcp.split();
    tokio::try_join!(
        async {
            tokio::io::copy(&mut read, &mut send).await?;
            send.finish()?;
            let _ = send.stopped().await;
            Ok::<_, anyhow::Error>(())
        },
        async {
            tokio::io::copy(&mut recv, &mut write).await?;
            write.shutdown().await?;
            Ok::<_, anyhow::Error>(())
        }
    )?;
    Ok(())
}

async fn serve(endpoint: Endpoint, port: u16, local: bool) -> Result<()> {
    ensure!(port != 0, "invalid port");
    let secret: [u8; 32] = rand::random();
    if !local {
        timeout(DIAL, endpoint.online())
            .await
            .context("no relay available")?;
    }
    let addr = if local {
        let bind = endpoint
            .bound_sockets()
            .into_iter()
            .find(|a| a.is_ipv4())
            .context("no IPv4")?;
        EndpointAddr::new(endpoint.id()).with_ip_addr(([127, 0, 0, 1], bind.port()).into())
    } else {
        endpoint.addr()
    };
    ready(format!(
        "enp1.{}",
        B64.encode(serde_json::to_vec(&(addr, secret))?)
    ));
    let gate = Arc::new(Semaphore::new(64));
    while let Some(incoming) = endpoint.accept().await {
        let Ok(permit) = gate.clone().try_acquire_owned() else {
            incoming.refuse();
            continue;
        };
        tokio::spawn(async move {
            let _permit = permit;
            if let Ok(Ok(conn)) = timeout(DIAL, incoming).await {
                if conn.alpn() == ALPN {
                    let _ = forward(conn, None, port, secret).await;
                }
            }
        });
    }
    Ok(())
}

async fn join(endpoint: Endpoint, token: &str, local: bool) -> Result<()> {
    ensure!(token.len() < 16384, "invalid ticket");
    let decoded = B64.decode(token.strip_prefix("enp1.").context("invalid invitation")?)?;
    let (addr, secret): (EndpointAddr, [u8; 32]) = serde_json::from_slice(&decoded)?;
    let allowed = RelayMode::Default.relay_map();
    ensure!(
        addr.relay_urls().all(|url| !local && allowed.contains(url)),
        "unsupported relay"
    );
    if local {
        ensure!(
            addr.ip_addrs().all(|a| a.ip().is_loopback()),
            "not loopback"
        );
    }
    let listener = TcpListener::bind(("127.0.0.1", 0)).await?;
    ready(format!("port:{}", listener.local_addr()?.port()));
    let gate = Arc::new(Semaphore::new(48));
    loop {
        let (tcp, _) = listener.accept().await?;
        let permit = gate.clone().acquire_owned().await?;
        let peer = addr.clone();
        let ep = endpoint.clone();
        tokio::spawn(async move {
            let _permit = permit;
            if let Ok(Ok(conn)) = timeout(DIAL, ep.connect(peer, ALPN)).await {
                let _ = forward(conn, Some(tcp), 0, secret).await;
            }
        });
    }
}

#[tokio::main(worker_threads = 2)]
async fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let mode = args.next().context("expected host or join")?;
    let local = args.any(|s| s == "--loopback-test");
    let arg = io::stdin().lock().lines().next().context("no input")??;
    let (tx, rx) = tokio::sync::oneshot::channel();
    std::thread::spawn(move || {
        let _ = io::stdin().read_line(&mut String::new());
        let _ = tx.send(());
    });
    let ep = Endpoint::builder(presets::Minimal)
        .relay_mode(if local {
            RelayMode::Disabled
        } else {
            RelayMode::Default
        })
        .alpns(vec![ALPN.to_vec()])
        .bind()
        .await?;
    tokio::select! {
      _=rx=>(),
      _=tokio::time::sleep(Duration::from_secs(8*3600))=>(),
      result=async{
        match mode.as_str(){
          "host"=>serve(ep.clone(),arg.trim().parse()?,local).await,
          "join"=>join(ep.clone(),arg.trim(),local).await,
          _=>bail!("unknown mode")
        }
      }=>result?,
    }
    ep.close().await;
    Ok(())
}
