//! LAN HTTPS clients authenticate a device key entered during pairing or saved in a trusted peer.

use std::str::FromStr;
use std::sync::Arc;
use std::time::Duration;

use reqwest::{redirect::Policy, Client, ClientBuilder};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{verify_tls12_signature, verify_tls13_signature, WebPkiSupportedAlgorithms};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::server::ParsedCertificate;
use rustls::{CertificateError, ClientConfig, DigitallySignedStruct, Error, SignatureScheme};

use crate::ClientError;

// RFC 8410 Ed25519 SubjectPublicKeyInfo with an absent parameters field and a 32-byte key.
const ED25519_SPKI_PREFIX: &[u8] = &[
    0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PeerFingerprint([u8; 16]);

impl PeerFingerprint {
    pub fn from_public_key(key: &[u8; 32]) -> Self {
        Self(lanvault_core::crypto::public_key_fingerprint_bytes(key))
    }
}

impl FromStr for PeerFingerprint {
    type Err = ClientError;

    fn from_str(value: &str) -> Result<Self, Self::Err> {
        let mut pin = [0; 16];
        hex::decode_to_slice(value.trim(), &mut pin).map_err(|_| {
            ClientError::InvalidInput("peer fingerprint must be 32 hexadecimal characters".into())
        })?;
        Ok(Self(pin))
    }
}

pub fn peer_http_builder(pin: PeerFingerprint) -> Result<ClientBuilder, ClientError> {
    let provider = rustls::crypto::ring::default_provider();
    let verifier = DeviceCertificateVerifier {
        pin,
        algorithms: provider.signature_verification_algorithms,
    };
    let config = ClientConfig::builder_with_provider(Arc::new(provider))
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(|error| ClientError::Crypto(error.to_string()))?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(verifier))
        .with_no_client_auth();
    Ok(Client::builder()
        .use_preconfigured_tls(config)
        .https_only(true)
        .redirect(Policy::none())
        .no_proxy()
        .connect_timeout(Duration::from_secs(5)))
}

/// Sends a replayable request whose operation is idempotent on the server.
pub(crate) async fn send_with_retry(
    request: reqwest::RequestBuilder,
) -> Result<reqwest::Response, ClientError> {
    const MAX_ATTEMPTS: u32 = 4;

    for attempt in 0..MAX_ATTEMPTS {
        let reply = request
            .try_clone()
            .ok_or_else(|| ClientError::InvalidInput("request body cannot be replayed".into()))?
            .send()
            .await;
        let wait = match reply {
            Ok(reply)
                if matches!(reply.status().as_u16(), 408 | 429 | 500 | 502 | 503 | 504)
                    && attempt + 1 < MAX_ATTEMPTS =>
            {
                reply
                    .headers()
                    .get(reqwest::header::RETRY_AFTER)
                    .and_then(|value| value.to_str().ok())
                    .and_then(|value| value.parse::<u64>().ok())
                    .map(|seconds| Duration::from_secs(seconds.min(30)))
            }
            Err(error)
                if !error.is_builder() && attempt + 1 < MAX_ATTEMPTS =>
            {
                None
            }
            result => return result.map_err(ClientError::from),
        };
        tokio::time::sleep(wait.unwrap_or_else(|| Duration::from_millis(400 << attempt))).await;
    }
    unreachable!("the last attempt returns its result");
}

#[derive(Debug)]
struct DeviceCertificateVerifier {
    pin: PeerFingerprint,
    algorithms: WebPkiSupportedAlgorithms,
}

impl ServerCertVerifier for DeviceCertificateVerifier {
    fn verify_server_cert(
        &self,
        certificate: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, Error> {
        let parsed = ParsedCertificate::try_from(certificate)?;
        let spki = parsed.subject_public_key_info();
        let key: &[u8; 32] = spki
            .as_ref()
            .strip_prefix(ED25519_SPKI_PREFIX)
            .and_then(|bytes| bytes.try_into().ok())
            .ok_or(Error::InvalidCertificate(CertificateError::BadEncoding))?;
        if PeerFingerprint::from_public_key(key) != self.pin {
            return Err(Error::InvalidCertificate(
                CertificateError::ApplicationVerificationFailure,
            ));
        }
        // Connection addresses can change; the pinned device key is the trust anchor.
        // rustls still verifies possession of the private key in CertificateVerify below.
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        verify_tls12_signature(message, certificate, signature, &self.algorithms)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        verify_tls13_signature(message, certificate, signature, &self.algorithms)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![SignatureScheme::ED25519]
    }
}

#[cfg(test)]
mod retry_tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    #[tokio::test]
    async fn retries_overload_and_a_lost_response_with_the_same_body() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            for attempt in 0..3 {
                let (mut connection, _) = listener.accept().await.unwrap();
                let mut received = Vec::new();
                let mut buffer = [0; 256];
                loop {
                    let count = connection.read(&mut buffer).await.unwrap();
                    assert!(count > 0);
                    received.extend_from_slice(&buffer[..count]);
                    if received.ends_with(b"transfer-test-data") {
                        break;
                    }
                    assert!(received.len() < 2048);
                }
                match attempt {
                    0 => connection.write_all(
                        b"HTTP/1.1 429 Too Many Requests\r\nRetry-After: 0\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    ).await.unwrap(),
                    1 => {}
                    _ => connection.write_all(
                        b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    ).await.unwrap(),
                }
            }
        });

        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let response = tokio::time::timeout(
            Duration::from_secs(5),
            send_with_retry(client.post(format!("http://{address}/transfer")).body("transfer-test-data")),
        ).await.unwrap().unwrap();
        assert_eq!(response.status(), reqwest::StatusCode::OK);
        server.await.unwrap();
    }
}
