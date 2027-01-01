//! margin-tor: Margin's Tor helper.
//!
//! Runs an embedded Arti client and serves a SOCKS5 proxy on a random localhost port.
//! Margin talks to it like this:
//!
//! * `margin-tor --state <dir> --cache <dir>`
//! * stdin is a lifeline: when it reaches EOF (Margin quit or crashed) the helper exits.
//! * stdout carries one JSON object per line:
//!   `{"event":"progress","percent":42}`, `{"event":"ready","port":54321}`,
//!   `{"event":"countries","exits":{"DE":120,...}}` (exit relays usable for HTTPS per country,
//!   re-sent whenever a new consensus changes it),
//!   `{"event":"route","key":"...","hops":[{"cc":"de"},...]}` (the circuit a tab's
//!   streams use, sent when it changes), `{"event":"stream_error","key":"...","message":"..."}`
//!   and `{"event":"fatal","message":"..."}`.
//! * SOCKS5 username = isolation key (one per tab, rotates with "Neue Identität"),
//!   password = exit country as ISO code ("de") or "auto". Streams with different credentials
//!   never share a circuit.

use std::collections::{BTreeMap, HashMap};
use std::io::Write;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::str::FromStr;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use arti_client::config::{BoolOrAuto, TorClientConfigBuilder};
use arti_client::{
    CountryCode, DangerouslyIntoTorAddr, DataStream, IntoTorAddr, IsolationToken, StreamPrefs,
    TorAddr, TorClient,
};
use futures::StreamExt;
use serde_json::json;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tor_geoip::HasCountryCode;
use tor_proto::client::stream::ClientStreamCtrl;

type Client = TorClient<tor_rtcompat::PreferredRuntime>;

/// How often the exit country list is recomputed; Arti fetches a new consensus about hourly.
const COUNTRY_REFRESH: Duration = Duration::from_secs(120);

fn emit(value: serde_json::Value) {
    let mut out = std::io::stdout().lock();
    let _ = writeln!(out, "{value}");
    let _ = out.flush();
}

fn fatal(message: impl std::fmt::Display) -> ! {
    emit(json!({ "event": "fatal", "message": message.to_string() }));
    std::process::exit(1);
}

fn argument(name: &str) -> String {
    let args: Vec<String> = std::env::args().collect();
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1).cloned())
        .unwrap_or_else(|| fatal(format!("missing {name}")))
}

/// State shared by all SOCKS connections.
#[derive(Default)]
struct Shared {
    /// One isolation token per (username, password) pair.
    tokens: Mutex<HashMap<String, IsolationToken>>,
    /// Last reported tunnel per isolation key, so routes are only sent when they change.
    routes: Mutex<HashMap<String, String>>,
}

impl Shared {
    fn token(&self, user: &str, pass: &str) -> IsolationToken {
        let mut tokens = self.tokens.lock().expect("poisoned");
        *tokens
            .entry(format!("{user}\u{0}{pass}"))
            .or_insert_with(IsolationToken::new)
    }
}

#[tokio::main]
async fn main() {
    let state = argument("--state");
    let cache = argument("--cache");

    // Lifeline: exit as soon as Margin's end of stdin closes.
    tokio::spawn(async {
        let mut stdin = tokio::io::stdin();
        let mut buf = [0u8; 64];
        loop {
            match stdin.read(&mut buf).await {
                Ok(0) | Err(_) => std::process::exit(0),
                Ok(_) => {}
            }
        }
    });

    let config = TorClientConfigBuilder::from_directories(state, cache)
        .build()
        .unwrap_or_else(|e| fatal(e));
    let client = TorClient::builder()
        .config(config)
        .create_unbootstrapped()
        .unwrap_or_else(|e| fatal(e));

    let mut events = client.bootstrap_events();
    tokio::spawn(async move {
        let mut last = -1;
        while let Some(status) = events.next().await {
            let percent = (status.as_frac() * 100.0).round() as i32;
            if percent != last {
                last = percent;
                emit(json!({ "event": "progress", "percent": percent }));
            }
        }
    });

    if let Err(e) = client.bootstrap().await {
        fatal(e);
    }

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))
        .await
        .unwrap_or_else(|e| fatal(e));
    let port = listener.local_addr().unwrap_or_else(|e| fatal(e)).port();
    emit(json!({ "event": "ready", "port": port }));

    tokio::spawn(report_countries(client.clone()));

    let shared = Arc::new(Shared::default());
    loop {
        let Ok((socket, _)) = listener.accept().await else { continue };
        let client = client.clone();
        let shared = shared.clone();
        tokio::spawn(async move {
            let _ = handle(client, shared, socket).await;
        });
    }
}

/// Counts exit relays that allow HTTPS per country and reports the list when it changes.
async fn report_countries(client: Arc<Client>) {
    let mut last: Option<BTreeMap<String, u32>> = None;
    loop {
        if let Some(netdir) = client
            .dirmgr()
            .ok()
            .and_then(|d| d.netdir(tor_netdir::Timeliness::Timely).ok())
        {
            let mut counts = BTreeMap::new();
            for relay in netdir.relays() {
                let details = relay.low_level_details();
                if details.is_flagged_exit() && details.supports_exit_port_ipv4(443) {
                    if let Some(cc) = relay.country_code() {
                        *counts.entry(cc.to_string().to_lowercase()).or_insert(0u32) += 1;
                    }
                }
            }
            if !counts.is_empty() && last.as_ref() != Some(&counts) {
                emit(json!({ "event": "countries", "exits": counts }));
                last = Some(counts);
            }
        }
        tokio::time::sleep(COUNTRY_REFRESH).await;
    }
}

enum Target {
    Domain(String),
    Ip(IpAddr),
}

async fn handle(client: Arc<Client>, shared: Arc<Shared>, mut socket: TcpStream) -> std::io::Result<()> {
    // Greeting: we only offer username/password (carries isolation and country) or none.
    if socket.read_u8().await? != 5 {
        return Ok(());
    }
    let count = socket.read_u8().await? as usize;
    let mut methods = vec![0u8; count];
    socket.read_exact(&mut methods).await?;

    let (user, pass) = if methods.contains(&2) {
        socket.write_all(&[5, 2]).await?;
        let _version = socket.read_u8().await?;
        let user = read_short_string(&mut socket).await?;
        let pass = read_short_string(&mut socket).await?;
        socket.write_all(&[1, 0]).await?;
        (user, pass)
    } else if methods.contains(&0) {
        socket.write_all(&[5, 0]).await?;
        (String::new(), String::new())
    } else {
        socket.write_all(&[5, 0xFF]).await?;
        return Ok(());
    };

    // Request: only CONNECT.
    let mut header = [0u8; 4];
    socket.read_exact(&mut header).await?;
    if header[0] != 5 || header[1] != 1 {
        return reply(&mut socket, 7).await;
    }
    let target = match header[3] {
        1 => {
            let mut b = [0u8; 4];
            socket.read_exact(&mut b).await?;
            Target::Ip(IpAddr::V4(Ipv4Addr::from(b)))
        }
        3 => Target::Domain(read_short_string(&mut socket).await?),
        4 => {
            let mut b = [0u8; 16];
            socket.read_exact(&mut b).await?;
            Target::Ip(IpAddr::V6(Ipv6Addr::from(b)))
        }
        _ => return reply(&mut socket, 8).await,
    };
    let port = socket.read_u16().await?;

    let is_onion = matches!(&target, Target::Domain(d) if d.ends_with(".onion"));
    let address: Result<TorAddr, _> = match &target {
        Target::Domain(d) => (d.as_str(), port).into_tor_addr(),
        Target::Ip(ip) => (*ip, port).into_tor_addr_dangerously(),
    };
    let Ok(address) = address else { return reply(&mut socket, 4).await };

    let mut prefs = StreamPrefs::new();
    prefs.set_isolation(shared.token(&user, &pass));
    prefs.connect_to_onion_services(BoolOrAuto::Explicit(true));
    if !is_onion {
        if let Ok(cc) = CountryCode::from_str(&pass.to_uppercase()) {
            prefs.exit_country(cc);
        }
    }

    match client.connect_with_prefs(address, &prefs).await {
        Ok(mut stream) => {
            report_route(&client, &shared, &user, &stream);
            socket.write_all(&[5, 0, 0, 1, 0, 0, 0, 0, 0, 0]).await?;
            let _ = tokio::io::copy_bidirectional(&mut socket, &mut stream).await;
            Ok(())
        }
        Err(error) => {
            emit(json!({ "event": "stream_error", "key": user, "message": error.to_string() }));
            reply(&mut socket, 4).await
        }
    }
}

async fn read_short_string(socket: &mut TcpStream) -> std::io::Result<String> {
    let length = socket.read_u8().await? as usize;
    let mut bytes = vec![0u8; length];
    socket.read_exact(&mut bytes).await?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

async fn reply(socket: &mut TcpStream, code: u8) -> std::io::Result<()> {
    socket.write_all(&[5, code, 0, 1, 0, 0, 0, 0, 0, 0]).await?;
    socket.shutdown().await
}

/// Reports which relays (and countries) the stream's circuit goes through.
fn report_route(client: &Client, shared: &Shared, key: &str, stream: &DataStream) {
    let Some(tunnel) = stream.client_stream_ctrl().and_then(|c| c.tunnel()) else { return };
    let id = tunnel.unique_id().to_string();
    {
        let mut routes = shared.routes.lock().expect("poisoned");
        if routes.get(key) == Some(&id) {
            return;
        }
        routes.insert(key.to_string(), id);
    }

    let netdir = client
        .dirmgr()
        .ok()
        .and_then(|d| d.netdir(tor_netdir::Timeliness::Timely).ok());
    let Some(path) = tunnel.all_paths().into_iter().next() else { return };
    let hops: Vec<serde_json::Value> = path
        .hops()
        .iter()
        .map(|hop| match hop.as_chan_target() {
            Some(target) => {
                let relay = netdir.as_ref().and_then(|nd| nd.by_ids(target));
                let cc = relay
                    .as_ref()
                    .and_then(|r| r.country_code())
                    .map(|c| c.to_string().to_lowercase());
                json!({ "cc": cc })
            }
            None => json!({ "cc": null, "virtual": true }),
        })
        .collect();
    emit(json!({ "event": "route", "key": key, "hops": hops }));
}
