use std::{env, io};
use tokio::net::TcpListener;

#[tokio::main]
async fn main() -> io::Result<()> {
    let args: Vec<_> = env::args().skip(1).collect();
    match args.as_slice() {
        [command] if command == "keygen" => {
            println!("{}", hex::encode(rand::random::<lanvault_relay::Key>()));
            Ok(())
        }
        [control, public] => {
            let key = lanvault_relay::read_key()?;
            let control = TcpListener::bind(control).await?;
            let public = TcpListener::bind(public).await?;
            eprintln!(
                "registration {} | clients {}",
                control.local_addr()?,
                public.local_addr()?
            );
            lanvault_relay::serve(control, public, key).await
        }
        _ => Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "usage: lanvault-relay keygen | lanvault-relay <registration-ip:port> <client-ip:port>",
        )),
    }
}
