//! One canonical HTTPS origin for pairing, renewal, backups, mirror and clipboard.
//! Keep DNS names intact so a new connection follows DDNS changes.

use std::net::{IpAddr, Ipv6Addr, SocketAddr};

use anyhow::{bail, Context, Result};

pub(crate) fn peer_origin(input: &str, port: u16) -> Result<String> {
    if port == 0 {
        bail!("peer port must be non-zero");
    }
    let host = input.trim();
    let literal = if let Some(inner) = host.strip_prefix('[').and_then(|s| s.strip_suffix(']')) {
        Some(IpAddr::V6(
            inner.parse().context("invalid bracketed IPv6 address")?,
        ))
    } else {
        host.parse::<IpAddr>().ok()
    };
    if let Some(ip) = literal {
        let ip = ip.to_canonical();
        if ip.is_unspecified()
            || ip.is_multicast()
            || matches!(ip, IpAddr::V4(v4) if v4.is_broadcast())
            || matches!(ip, IpAddr::V6(v6) if v6.is_unicast_link_local())
        {
            bail!("peer must be a unicast address usable without an interface scope");
        }
        return Ok(format!("https://{}", SocketAddr::new(ip, port)));
    }

    // Only a host is allowed here. Reject userinfo, schemes, paths, port smuggling
    // and alternative numeric IPv4 spellings interpreted by URL parsers.
    let host = host.strip_suffix('.').unwrap_or(host).to_ascii_lowercase();
    if host.len() > 253
        || host.split('.').any(|label| {
            label.is_empty()
                || label.len() > 63
                || label.starts_with('-')
                || label.ends_with('-')
                || !label
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        })
    {
        bail!("expected an IPv4 address, IPv6 address or DNS name without a port or scheme");
    }
    let origin = format!("https://{host}:{port}");
    let parsed = reqwest::Url::parse(&origin).context("invalid peer DNS name")?;
    if parsed.domain() != Some(host.as_str()) {
        bail!("ambiguous numeric peer address");
    }
    Ok(origin)
}

pub(crate) fn origin_host(origin: &str) -> Option<&str> {
    let (host, _) = origin.strip_prefix("https://")?.rsplit_once(':')?;
    Some(
        host.strip_prefix('[')
            .and_then(|s| s.strip_suffix(']'))
            .unwrap_or(host),
    )
}

pub(crate) fn restore_origin(saved: &str, addr: SocketAddr) -> String {
    // Legacy records could contain a different scheme. Rebuild those records
    // from the last successful socket instead of trusting arbitrary URL fields.
    origin_host(saved)
        .and_then(|host| peer_origin(host, addr.port()).ok())
        .filter(|origin| origin == saved)
        .unwrap_or_else(|| format!("https://{addr}"))
}

fn usable_v6(ip: Ipv6Addr) -> bool {
    !ip.is_loopback()
        && !ip.is_unspecified()
        && !ip.is_multicast()
        && !ip.is_unicast_link_local()
        && ip.to_ipv4_mapped().is_none()
}

pub(crate) fn ipv6_addresses() -> Vec<String> {
    let mut addresses: Vec<_> = if_addrs::get_if_addrs()
        .unwrap_or_default()
        .into_iter()
        .filter(|iface| iface.oper_status != if_addrs::IfOperStatus::Down)
        .filter_map(|iface| match iface.ip() {
            IpAddr::V6(ip) if usable_v6(ip) => Some(ip),
            _ => None,
        })
        .collect();
    addresses.sort_unstable();
    addresses.dedup();
    addresses.into_iter().map(|ip| ip.to_string()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_ips_and_preserves_dns_across_restart() {
        let addr = "192.0.2.1:443".parse().unwrap();
        for (input, expected) in [
            ("[2001:db8::1]", "https://[2001:db8::1]:443"),
            ("2001:db8::1", "https://[2001:db8::1]:443"),
            ("::ffff:192.0.2.1", "https://192.0.2.1:443"),
            ("192.0.2.1", "https://192.0.2.1:443"),
            ("Nas.Example.Org.", "https://nas.example.org:443"),
        ] {
            assert_eq!(peer_origin(input, 443).unwrap(), expected);
            assert_eq!(restore_origin(expected, addr), expected);
        }
        for saved in [
            "http://nas.example.org:443",
            "https://a@b:443",
            "https://a:1234",
        ] {
            assert_eq!(restore_origin(saved, addr), "https://192.0.2.1:443");
        }
    }

    #[test]
    fn rejects_ambiguous_or_non_unicast_hosts() {
        for invalid in [
            "",
            "https://example.org",
            "example.org:443",
            "a@b",
            "a#b",
            "a/../b",
            "a..b",
            "127.1",
            "0x7f000001",
            "[192.0.2.1]",
            "[::1]:443",
            "0.0.0.0",
            "::",
            "ff02::1",
            "fe80::1",
            "255.255.255.255",
            "::ffff:0.0.0.0",
        ] {
            assert!(peer_origin(invalid, 7842).is_err(), "{invalid}");
        }
        assert!(peer_origin("localhost", 0).is_err());
    }
}
