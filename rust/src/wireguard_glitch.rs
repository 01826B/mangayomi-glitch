use anyhow::{anyhow, bail, Context as _, Result};
use base64::Engine;
use boringtun::noise::{Tunn, TunnResult};
use boringtun::x25519::{PublicKey, StaticSecret};
use futures_sink::Sink;
use futures_util::Stream;
use parking_lot::Mutex;
use std::collections::{BTreeMap, HashMap};
use std::ffi::{c_char, CStr, CString};
use std::hash::{BuildHasher, RandomState};
use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock};
use std::task::{Context, Poll};
use std::time::{Duration, Instant};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream, UdpSocket};
use tokio::runtime::Runtime;
use tokio::sync::{mpsc, watch, Semaphore};
use tokio_smoltcp::device::{AsyncDevice, DeviceCapabilities, Packet};
use tokio_smoltcp::smoltcp::iface;
use tokio_smoltcp::smoltcp::phy::Medium;
use tokio_smoltcp::smoltcp::wire::{HardwareAddress, IpAddress, IpCidr};
use tokio_smoltcp::{Net, NetConfig};
use tokio_util::sync::{CancellationToken, PollSender};

const DEFAULT_MTU: usize = 1420;
const DEFAULT_DNS: Ipv4Addr = Ipv4Addr::new(1, 1, 1, 1);
const START_TIMEOUT: Duration = Duration::from_secs(10);
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
const HANDSHAKE_WAIT: Duration = Duration::from_secs(6);
const PROBE_AFTER: Duration = Duration::from_secs(5);
const STALL_AFTER: Duration = Duration::from_secs(12);
const RECEIVE_BUFFER: usize = 512 * 1024;
const SEND_BUFFER: usize = 64 * 1024;
const MAX_CONNECTIONS: usize = if cfg!(test) { 16 } else { 256 };
const DNS_MAX_TTL: u32 = 300;
const DNS_MAX_ENTRIES: usize = 256;
const DNS_A: u8 = 1;
const DNS_AAAA: u8 = 28;
const NO_HANDSHAKE: &str =
    "WireGuard handshake has not completed (wrong key or endpoint unreachable)";

#[derive(Debug, Clone, PartialEq)]
struct Config {
    private_key: [u8; 32],
    address: Ipv4Addr,
    dns: Ipv4Addr,
    mtu: usize,
    public_key: [u8; 32],
    preshared_key: Option<[u8; 32]>,
    endpoint: String,
    keepalive: Option<u16>,
}

fn key(name: &str, value: &str) -> Result<[u8; 32]> {
    base64::engine::general_purpose::STANDARD
        .decode(value)
        .ok()
        .and_then(|bytes| bytes.try_into().ok())
        .ok_or_else(|| anyhow!("{name} is not a 32-byte base64 key"))
}

fn first_v4(value: &str) -> Option<Ipv4Addr> {
    value
        .split(',')
        .find_map(|item| item.trim().split('/').next()?.parse().ok())
}

fn parse(text: &str) -> Result<Config> {
    let (mut private_key, mut address, mut dns, mut mtu) = (None, None, None, None);
    let (mut public_key, mut preshared_key, mut endpoint, mut keepalive) = (None, None, None, None);
    let (mut interfaces, mut peers, mut any_address) = (0, 0, false);
    for line in text.lines() {
        let line = line.split('#').next().unwrap_or("").trim();
        if line.eq_ignore_ascii_case("[Interface]") {
            interfaces += 1;
        } else if line.eq_ignore_ascii_case("[Peer]") {
            peers += 1;
        }
        let Some((name, value)) = line.split_once('=') else {
            continue;
        };
        let value = value.trim();
        match name.trim().to_ascii_lowercase().as_str() {
            "privatekey" => private_key = Some(key("PrivateKey", value)?),
            "publickey" => public_key = Some(key("PublicKey", value)?),
            "presharedkey" => preshared_key = Some(key("PresharedKey", value)?),
            "address" => {
                any_address = true;
                address = address.or_else(|| first_v4(value));
            }
            "dns" => dns = dns.or_else(|| first_v4(value)),
            "mtu" => {
                let value: usize = value
                    .parse()
                    .map_err(|_| anyhow!("MTU is not a number: {value}"))?;
                if !(576..=1500).contains(&value) {
                    bail!("MTU must be between 576 and 1500: {value}");
                }
                mtu = Some(value);
            }
            "endpoint" => {
                let valid = value.rsplit_once(':').is_some_and(|(host, port)| {
                    !host.is_empty() && port.parse::<u16>().is_ok_and(|port| port != 0)
                });
                if !valid {
                    bail!("Endpoint must be host:port: {value}");
                }
                endpoint = Some(value.to_string());
            }
            "persistentkeepalive" => {
                keepalive =
                    match value {
                        "off" | "0" => None,
                        _ => Some(value.parse().map_err(|_| {
                            anyhow!("PersistentKeepalive is not a number: {value}")
                        })?),
                    }
            }
            _ => {}
        }
    }
    if interfaces == 0 || peers == 0 {
        bail!("not a WireGuard configuration: [Interface] and [Peer] sections are required");
    }
    if peers > 1 {
        bail!("only one [Peer] is supported");
    }
    Ok(Config {
        private_key: private_key.ok_or_else(|| anyhow!("missing PrivateKey in [Interface]"))?,
        address: address.ok_or_else(|| match any_address {
            true => anyhow!("Address has no IPv4 address (IPv6-only tunnels are not supported)"),
            false => anyhow!("missing Address in [Interface]"),
        })?,
        dns: dns.unwrap_or(DEFAULT_DNS),
        mtu: mtu.unwrap_or(DEFAULT_MTU),
        public_key: public_key.ok_or_else(|| anyhow!("missing PublicKey in [Peer]"))?,
        preshared_key,
        endpoint: endpoint.ok_or_else(|| anyhow!("missing Endpoint in [Peer]"))?,
        keepalive,
    })
}

#[derive(Default)]
struct Status {
    handshake: Option<Instant>,
    packet: Option<Instant>,
    error: Option<String>,
    rx_bytes: u64,
    tx_bytes: u64,
}

struct Device {
    caps: DeviceCapabilities,
    rx: mpsc::Receiver<Packet>,
    tx: PollSender<Packet>,
}

impl Stream for Device {
    type Item = io::Result<Packet>;
    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        self.rx.poll_recv(cx).map(|packet| packet.map(Ok))
    }
}

impl Sink<Packet> for Device {
    type Error = io::Error;
    fn poll_ready(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        self.tx
            .poll_reserve(cx)
            .map_err(|_| io::ErrorKind::BrokenPipe.into())
    }
    fn start_send(mut self: Pin<&mut Self>, item: Packet) -> io::Result<()> {
        self.tx
            .send_item(item)
            .map_err(|_| io::ErrorKind::BrokenPipe.into())
    }
    fn poll_flush(self: Pin<&mut Self>, _: &mut Context<'_>) -> Poll<io::Result<()>> {
        Poll::Ready(Ok(()))
    }
    fn poll_close(self: Pin<&mut Self>, _: &mut Context<'_>) -> Poll<io::Result<()>> {
        Poll::Ready(Ok(()))
    }
}

impl AsyncDevice for Device {
    fn capabilities(&self) -> &DeviceCapabilities {
        &self.caps
    }
}

fn stack(address: Ipv4Addr, mtu: usize) -> (Net, mpsc::Receiver<Packet>, mpsc::Sender<Packet>) {
    let (to_tunnel, from_stack) = mpsc::channel(1024);
    let (to_stack, from_tunnel) = mpsc::channel(4096);
    let mut caps = DeviceCapabilities::default();
    caps.medium = Medium::Ip;
    caps.max_transmission_unit = mtu;
    let device = Device {
        caps,
        rx: from_tunnel,
        tx: PollSender::new(to_tunnel),
    };
    let mut interface = iface::Config::new(HardwareAddress::Ip);
    interface.random_seed = RandomState::new().hash_one(0);
    let mut config = NetConfig::new(interface, IpCidr::new(IpAddress::Ipv4(address), 0), vec![]);
    config.buffer_size.tcp_rx_size = RECEIVE_BUFFER;
    config.buffer_size.tcp_tx_size = SEND_BUFFER;
    (Net::new(device, config), from_stack, to_stack)
}

fn publish(tunn: &Tunn, status: &Mutex<Status>, up: &watch::Sender<bool>) -> bool {
    let (age, tx_bytes, rx_bytes, ..) = tunn.stats();
    let mut status = status.lock();
    status.handshake = age.and_then(|age| Instant::now().checked_sub(age));
    status.tx_bytes = tx_bytes as u64;
    status.rx_bytes = rx_bytes as u64;
    up.send_if_modified(|value| std::mem::replace(value, age.is_some()) != age.is_some());
    age.is_some()
}

#[allow(clippy::too_many_arguments)]
async fn run(
    mut tunn: Tunn,
    udp: UdpSocket,
    endpoint: SocketAddr,
    mut from_stack: mpsc::Receiver<Packet>,
    to_stack: mpsc::Sender<Packet>,
    status: Arc<Mutex<Status>>,
    up: watch::Sender<bool>,
    cut: watch::Sender<u32>,
    active: Arc<AtomicUsize>,
    stop: CancellationToken,
) {
    let mut datagram = vec![0u8; 65536];
    let mut out = vec![0u8; 65536];
    let mut tick = tokio::time::interval(Duration::from_millis(250));
    let (mut quiet_since, mut probed) = (Instant::now(), Instant::now());
    let fail = |what: &str, error: String| status.lock().error = Some(format!("{what}: {error}"));
    if let TunnResult::WriteToNetwork(bytes) = tunn.format_handshake_initiation(&mut out, false) {
        if let Err(error) = udp.send_to(bytes, endpoint).await {
            fail("udp send", error.to_string());
        }
    }
    loop {
        tokio::select! {
            _ = stop.cancelled() => break,
            packet = from_stack.recv() => {
                let Some(packet) = packet else { break };
                match tunn.encapsulate(&packet, &mut out) {
                    TunnResult::WriteToNetwork(bytes) => {
                        if let Err(error) = udp.send_to(bytes, endpoint).await {
                            fail("udp send", error.to_string());
                        }
                    }
                    TunnResult::Err(error) => fail("encapsulate", format!("{error:?}")),
                    _ => {}
                }
            }
            received = udp.recv_from(&mut datagram) => {
                let length = match received {
                    Ok((length, _)) => length,
                    Err(error) => {
                        fail("udp receive", error.to_string());
                        tokio::time::sleep(Duration::from_millis(100)).await;
                        continue;
                    }
                };
                let mut input = &datagram[..length];
                loop {
                    let result = tunn.decapsulate(None, input, &mut out);
                    if !matches!(result, TunnResult::Err(_)) {
                        quiet_since = Instant::now();
                        let mut status = status.lock();
                        status.packet = Some(quiet_since);
                        status.error = None;
                    }
                    match result {
                        TunnResult::WriteToNetwork(bytes) => {
                            if let Err(error) = udp.send_to(bytes, endpoint).await {
                                fail("udp send", error.to_string());
                            }
                            input = &[];
                            continue;
                        }
                        TunnResult::WriteToTunnelV4(packet, _)
                        | TunnResult::WriteToTunnelV6(packet, _) => {
                            let _ = to_stack.try_send(packet.to_vec());
                        }
                        TunnResult::Err(error) => fail("decapsulate", format!("{error:?}")),
                        TunnResult::Done => {}
                    }
                    break;
                }
                publish(&tunn, &status, &up);
            }
            _ = tick.tick() => {
                match tunn.update_timers(&mut out) {
                    TunnResult::WriteToNetwork(bytes) => {
                        if let Err(error) = udp.send_to(bytes, endpoint).await {
                            fail("udp send", error.to_string());
                        }
                    }
                    TunnResult::Err(error) => fail("handshake", format!("{error:?}")),
                    _ => {}
                }
                let live = publish(&tunn, &status, &up);
                let busy = active.load(Ordering::Relaxed) > 0;
                if !live || !busy {
                    quiet_since = Instant::now();
                }
                let probe = if !live {
                    busy.then_some(false)
                } else if quiet_since.elapsed() >= STALL_AFTER {
                    fail("stalled", format!("nothing from the exit node for {} s", STALL_AFTER.as_secs()));
                    cut.send_modify(|count| *count += 1);
                    quiet_since = Instant::now();
                    None
                } else if quiet_since.elapsed() >= PROBE_AFTER && probed.elapsed() >= PROBE_AFTER {
                    probed = Instant::now();
                    Some(true)
                } else {
                    None
                };
                if let Some(force) = probe {
                    if let TunnResult::WriteToNetwork(bytes) = tunn.format_handshake_initiation(&mut out, force) {
                        let _ = udp.send_to(bytes, endpoint).await;
                    }
                }
            }
        }
    }
}

type DnsCache = Mutex<HashMap<String, (Ipv4Addr, Instant)>>;

fn dns_query(id: u16, host: &str, kind: u8) -> Result<Vec<u8>> {
    let mut query = vec![(id >> 8) as u8, id as u8, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    for label in host.split('.') {
        if label.is_empty() || label.len() > 63 {
            bail!("invalid host name {host}");
        }
        query.push(label.len() as u8);
        query.extend_from_slice(label.as_bytes());
    }
    query.extend_from_slice(&[0, 0, kind, 0, 1]);
    Ok(query)
}

fn dns_skip_name(message: &[u8], mut index: usize) -> Option<usize> {
    loop {
        let length = *message.get(index)? as usize;
        if length & 0xc0 == 0xc0 {
            return Some(index + 2);
        }
        index += 1 + length;
        if length == 0 {
            return Some(index);
        }
    }
}

fn dns_answer(message: &[u8], id: u16, kind: u8) -> Option<(Ipv4Addr, u32)> {
    if message.len() < 12 || message[..2] != id.to_be_bytes() || message[3] & 0x0f != 0 {
        return None;
    }
    let mut index = 12;
    for _ in 0..u16::from_be_bytes([message[4], message[5]]) {
        index = dns_skip_name(message, index)? + 4;
    }
    for _ in 0..u16::from_be_bytes([message[6], message[7]]) {
        index = dns_skip_name(message, index)?;
        let head = message.get(index..index + 10)?;
        let length = u16::from_be_bytes([head[8], head[9]]) as usize;
        let data = message.get(index + 10..index + 10 + length)?;
        if head[..4] == [0, kind, 0, 1] && length >= 4 {
            return Some((
                Ipv4Addr::new(data[0], data[1], data[2], data[3]),
                u32::from_be_bytes([head[4], head[5], head[6], head[7]]),
            ));
        }
        index += 10 + length;
    }
    None
}

async fn dns_ask(
    net: &Net,
    server: Ipv4Addr,
    name: &str,
    kind: u8,
) -> Result<Option<(Ipv4Addr, u32)>> {
    let socket = net.udp_bind((Ipv4Addr::UNSPECIFIED, 0).into()).await?;
    let id = RandomState::new().hash_one(0) as u16;
    let query = dns_query(id, name, kind)?;
    let mut reply = [0u8; 1500];
    for _ in 0..3 {
        socket.send_to(&query, (server, 53).into()).await?;
        if let Ok(received) =
            tokio::time::timeout(Duration::from_secs(2), socket.recv_from(&mut reply)).await
        {
            return Ok(dns_answer(&reply[..received?.0], id, kind));
        }
    }
    bail!("DNS server {server} did not answer through the tunnel")
}

async fn resolve(shared: &Shared, host: &str) -> Result<Ipv4Addr> {
    let name = host.trim_end_matches('.').to_ascii_lowercase();
    if let Some((address, until)) = shared.dns_cache.lock().get(&name) {
        if Instant::now() < *until {
            return Ok(*address);
        }
    }
    let Some((address, ttl)) = dns_ask(&shared.net, shared.dns, &name, DNS_A).await? else {
        if dns_ask(&shared.net, shared.dns, &name, DNS_AAAA)
            .await?
            .is_some()
        {
            bail!("{host} has only IPv6 addresses and the tunnel is IPv4 only");
        }
        bail!("DNS server {} has no address for {host}", shared.dns)
    };
    let mut cache = shared.dns_cache.lock();
    if cache.len() >= DNS_MAX_ENTRIES {
        cache.clear();
    }
    let until = Instant::now() + Duration::from_secs(ttl.min(DNS_MAX_TTL) as u64);
    cache.insert(name, (address, until));
    Ok(address)
}

struct Shared {
    net: Net,
    dns: Ipv4Addr,
    dns_cache: DnsCache,
    active: Arc<AtomicUsize>,
    status: Arc<Mutex<Status>>,
    up: watch::Receiver<bool>,
    cut: watch::Receiver<u32>,
}

struct Tunnel {
    port: u16,
    stop: CancellationToken,
    status: Arc<Mutex<Status>>,
}

impl Drop for Tunnel {
    fn drop(&mut self) {
        self.stop.cancel();
    }
}

async fn start(config: Config) -> Result<Tunnel> {
    let endpoint = tokio::time::timeout(START_TIMEOUT, tokio::net::lookup_host(&config.endpoint))
        .await
        .map_err(|_| anyhow!("timed out resolving endpoint {}", config.endpoint))?
        .with_context(|| format!("cannot resolve endpoint {}", config.endpoint))?
        .next()
        .ok_or_else(|| anyhow!("endpoint {} has no address", config.endpoint))?;
    let local: SocketAddr = match endpoint {
        SocketAddr::V4(_) => (Ipv4Addr::UNSPECIFIED, 0).into(),
        SocketAddr::V6(_) => (std::net::Ipv6Addr::UNSPECIFIED, 0).into(),
    };
    let udp = UdpSocket::bind(local)
        .await
        .context("cannot open a UDP socket")?;
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))
        .await
        .context("cannot open the local proxy port")?;
    let port = listener.local_addr()?.port();

    let tunn = Tunn::new(
        StaticSecret::from(config.private_key),
        PublicKey::from(config.public_key),
        config.preshared_key,
        config.keepalive,
        0,
        None,
    );
    let stop = CancellationToken::new();
    let active = Arc::new(AtomicUsize::new(0));
    let status = Arc::new(Mutex::new(Status::default()));
    let (up, up_receiver) = watch::channel(false);
    let (cut, cut_receiver) = watch::channel(0);
    let (net, from_stack, to_stack) = stack(config.address, config.mtu);
    tokio::spawn(run(
        tunn,
        udp,
        endpoint,
        from_stack,
        to_stack,
        status.clone(),
        up,
        cut,
        active.clone(),
        stop.clone(),
    ));
    let shared = Arc::new(Shared {
        net,
        dns: config.dns,
        dns_cache: Default::default(),
        active,
        status: status.clone(),
        up: up_receiver,
        cut: cut_receiver,
    });
    tokio::spawn(accept(listener, shared, stop.clone()));
    Ok(Tunnel { port, stop, status })
}

async fn accept(listener: TcpListener, shared: Arc<Shared>, stop: CancellationToken) {
    let limit = Arc::new(Semaphore::new(MAX_CONNECTIONS));
    loop {
        let mut client = tokio::select! {
            _ = stop.cancelled() => break,
            accepted = listener.accept() => match accepted {
                Ok((client, _)) => client,
                Err(_) => continue,
            },
        };
        let Ok(permit) = limit.clone().try_acquire_owned() else {
            continue;
        };
        let (shared, stop) = (shared.clone(), stop.clone());
        tokio::spawn(async move {
            let _permit = permit;
            let relaying = AtomicBool::new(false);
            let mut cut = shared.cut.clone();
            cut.mark_unchanged();
            shared.active.fetch_add(1, Ordering::Relaxed);
            let was_cut = tokio::select! {
                _ = stop.cancelled() => false,
                _ = serve(&mut client, &shared, &relaying) => false,
                _ = cut.changed() => true,
            };
            if was_cut && !relaying.load(Ordering::Relaxed) {
                refuse(&mut client, "the exit node does not answer").await;
            }
            shared.active.fetch_sub(1, Ordering::Relaxed);
        });
    }
}

async fn serve(client: &mut TcpStream, shared: &Shared, relaying: &AtomicBool) {
    if let Err(error) = proxy(client, shared, relaying).await {
        if !relaying.load(Ordering::Relaxed) {
            refuse(client, &format!("{error:#}")).await;
        }
    }
}

async fn refuse(client: &mut TcpStream, why: &str) {
    let response = format!(
        "HTTP/1.1 502 Bad Gateway\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{why}\n",
        why.len() + 1
    );
    let _ = client.write_all(response.as_bytes()).await;
}

fn explain(shared: &Shared, message: impl std::fmt::Display) -> anyhow::Error {
    match &shared.status.lock().error {
        Some(error) => anyhow!("{message} ({error})"),
        None => anyhow!("{message}"),
    }
}

struct Request {
    head: Vec<u8>,
    end: usize,
    line_end: usize,
}

impl Request {
    async fn read(client: &mut TcpStream) -> Result<Self> {
        let mut head = Vec::with_capacity(1024);
        let end = loop {
            if let Some(index) = head.windows(4).position(|window| window == b"\r\n\r\n") {
                break index + 4;
            }
            if head.len() > 32 * 1024 || client.read_buf(&mut head).await? == 0 {
                bail!("bad proxy request");
            }
        };
        let line_end = head.iter().position(|byte| *byte == b'\r').unwrap_or(end);
        Ok(Self {
            head,
            end,
            line_end,
        })
    }

    fn target(&self) -> Result<(&str, &str, &str)> {
        let line = std::str::from_utf8(&self.head[..self.line_end]).context("bad request line")?;
        let mut parts = line.split(' ');
        let (method, target) = (parts.next().unwrap_or(""), parts.next().unwrap_or(""));
        let authority = match method {
            "CONNECT" => target,
            _ => {
                let rest = target
                    .strip_prefix("http://")
                    .ok_or_else(|| anyhow!("unsupported proxy request"))?;
                &rest[..rest.find('/').unwrap_or(rest.len())]
            }
        };
        Ok((method, target, authority))
    }
}

async fn proxy(client: &mut TcpStream, shared: &Shared, relaying: &AtomicBool) -> Result<()> {
    let request = Request::read(client).await?;
    let (head, end, line_end) = (&request.head, request.end, request.line_end);
    let (method, target, authority) = request.target()?;

    let mut up = shared.up.clone();
    if !loopback(authority)
        && !matches!(
            tokio::time::timeout(HANDSHAKE_WAIT, up.wait_for(|up| *up)).await,
            Ok(Ok(_))
        )
    {
        return Err(explain(shared, NO_HANDSHAKE));
    }
    if method == "CONNECT" {
        let mut upstream = connect(shared, target, 443).await?;
        relaying.store(true, Ordering::Relaxed);
        client
            .write_all(b"HTTP/1.1 200 Connection established\r\n\r\n")
            .await?;
        upstream.write_all(&head[end..]).await?;
        tokio::io::copy_bidirectional(client, &mut upstream).await?;
        return Ok(());
    }
    let path = &target["http://".len() + authority.len()..];
    let mut upstream = connect(shared, authority, 80).await?;
    relaying.store(true, Ordering::Relaxed);
    let path = if path.is_empty() { "/" } else { path };
    upstream
        .write_all(format!("{method} {path} HTTP/1.1").as_bytes())
        .await?;
    upstream.write_all(&closing(&head[line_end..end])).await?;
    upstream.write_all(&head[end..]).await?;
    tokio::io::copy_bidirectional(client, &mut upstream).await?;
    Ok(())
}

fn closing(headers: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(headers.len() + 24);
    for line in headers.split(|byte| *byte == b'\n') {
        let name = line.split(|byte| *byte == b':').next().unwrap_or(&[]);
        if line.len() <= 1
            || name.eq_ignore_ascii_case(b"connection")
            || name.eq_ignore_ascii_case(b"proxy-connection")
        {
            continue;
        }
        out.extend_from_slice(line);
        out.push(b'\n');
    }
    let mut head = b"\r\n".to_vec();
    head.extend_from_slice(&out);
    head.extend_from_slice(b"Connection: close\r\n\r\n");
    head
}

fn split_port(authority: &str, default_port: u16) -> Result<(&str, u16)> {
    Ok(match authority.rsplit_once(':') {
        Some((host, port)) => (host, port.parse().context("bad port")?),
        None => (authority, default_port),
    })
}

fn loopback(authority: &str) -> bool {
    let host = authority
        .rsplit_once(':')
        .map_or(authority, |(host, _)| host);
    host.eq_ignore_ascii_case("localhost")
        || host
            .parse::<Ipv4Addr>()
            .is_ok_and(|address| address.is_loopback())
}

trait Upstream: AsyncRead + AsyncWrite + Unpin + Send {}
impl<T: AsyncRead + AsyncWrite + Unpin + Send> Upstream for T {}

async fn connect(shared: &Shared, authority: &str, default_port: u16) -> Result<Box<dyn Upstream>> {
    if loopback(authority) {
        let (_, port) = split_port(authority, default_port)?;
        let local = TcpStream::connect((Ipv4Addr::LOCALHOST, port))
            .await
            .with_context(|| format!("connecting to this device on port {port}"))?;
        return Ok(Box::new(local));
    }
    if authority.starts_with('[') {
        bail!("IPv6 destinations are not supported");
    }
    let (host, port) = split_port(authority, default_port)?;
    let attempt = async {
        let address = match host.parse::<IpAddr>() {
            Ok(IpAddr::V4(address)) => address,
            Ok(IpAddr::V6(_)) => bail!("IPv6 destinations are not supported"),
            Err(_) => resolve(shared, host).await?,
        };
        let stream = shared
            .net
            .tcp_connect((address, port).into())
            .await
            .with_context(|| format!("connecting to {host}:{port}"))?;
        Ok(Box::new(stream) as Box<dyn Upstream>)
    };
    match tokio::time::timeout(CONNECT_TIMEOUT, attempt).await {
        Ok(result) => result.map_err(|error| explain(shared, format!("{error:#}"))),
        Err(_) => Err(explain(
            shared,
            format!("timed out connecting to {host}:{port}"),
        )),
    }
}

static TUNNELS: Mutex<BTreeMap<i64, Tunnel>> = Mutex::new(BTreeMap::new());
static NEXT_HANDLE: AtomicI64 = AtomicI64::new(1);

fn runtime() -> &'static Runtime {
    static RUNTIME: OnceLock<Runtime> = OnceLock::new();
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("glitch-wireguard")
            .enable_all()
            .build()
            .expect("WireGuard runtime")
    })
}

fn c_text(text: String) -> *mut c_char {
    CString::new(text.replace('\0', " "))
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

#[repr(C)]
pub struct GlitchWireguardStatus {
    pub handshake_age_ms: i64,
    pub packet_age_ms: i64,
    pub rx_bytes: u64,
    pub tx_bytes: u64,
    pub error: *mut c_char,
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn glitch_wireguard_start(
    config: *const c_char,
    port: *mut u16,
    error: *mut *mut c_char,
) -> i64 {
    let result = std::panic::catch_unwind(|| {
        if config.is_null() || port.is_null() {
            bail!("missing argument");
        }
        let text = unsafe { CStr::from_ptr(config) }
            .to_str()
            .context("configuration is not UTF-8")?;
        let tunnel = runtime().block_on(start(parse(text)?))?;
        let handle = NEXT_HANDLE.fetch_add(1, Ordering::Relaxed);
        unsafe { *port = tunnel.port };
        TUNNELS.lock().insert(handle, tunnel);
        Ok(handle)
    })
    .unwrap_or_else(|_| Err(anyhow!("WireGuard tunnel failed to start")));
    match result {
        Ok(handle) => handle,
        Err(failure) => {
            if !error.is_null() {
                unsafe { *error = c_text(format!("{failure:#}")) };
            }
            0
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn glitch_wireguard_check(config: *const c_char) -> *mut c_char {
    if config.is_null() {
        return c_text("missing argument".into());
    }
    let checked = std::panic::catch_unwind(|| {
        let text = unsafe { CStr::from_ptr(config) }
            .to_str()
            .context("configuration is not UTF-8")?;
        parse(text).map(drop)
    })
    .unwrap_or_else(|_| Err(anyhow!("configuration could not be read")));
    checked.map_or_else(
        |failure| c_text(format!("{failure:#}")),
        |_| std::ptr::null_mut(),
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn glitch_wireguard_stop(handle: i64) -> i32 {
    std::panic::catch_unwind(|| TUNNELS.lock().remove(&handle).is_some() as i32).unwrap_or(0)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn glitch_wireguard_status(
    handle: i64,
    status: *mut GlitchWireguardStatus,
) -> i32 {
    std::panic::catch_unwind(|| {
        let tunnels = TUNNELS.lock();
        let Some(tunnel) = tunnels.get(&handle).filter(|_| !status.is_null()) else {
            return 0;
        };
        let current = tunnel.status.lock();
        let age =
            |since: Option<Instant>| since.map_or(-1, |since| since.elapsed().as_millis() as i64);
        unsafe {
            *status = GlitchWireguardStatus {
                handshake_age_ms: age(current.handshake),
                packet_age_ms: age(current.packet),
                rx_bytes: current.rx_bytes,
                tx_bytes: current.tx_bytes,
                error: current.error.clone().map_or(std::ptr::null_mut(), c_text),
            }
        };
        1
    })
    .unwrap_or(0)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn glitch_wireguard_free(text: *mut c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}

static ROUTES: Mutex<BTreeMap<String, u16>> = Mutex::new(BTreeMap::new());

unsafe fn route_name(name: *const c_char) -> Option<String> {
    if name.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(name) }
        .to_str()
        .ok()
        .map(str::to_string)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn glitch_wireguard_route_set(name: *const c_char, port: u16) {
    let Some(name) = (unsafe { route_name(name) }) else {
        return;
    };
    let mut routes = ROUTES.lock();
    if port == 0 {
        routes.remove(&name);
    } else {
        routes.insert(name, port);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn glitch_wireguard_route_get(name: *const c_char) -> u16 {
    unsafe { route_name(name) }
        .and_then(|name| ROUTES.lock().get(&name).copied())
        .unwrap_or(0)
}

const SWITCH_PORT: u16 = 47653;
static SWITCH: OnceLock<(u16, watch::Sender<u16>)> = OnceLock::new();

async fn switch_accept(listener: TcpListener, upstream: watch::Receiver<u16>) {
    loop {
        let Ok((mut client, _)) = listener.accept().await else {
            continue;
        };
        let mut upstream = upstream.clone();
        tokio::spawn(async move {
            let port = *upstream.borrow_and_update();
            tokio::select! {
                _ = upstream.changed() => {}
                result = switch_serve(&mut client, port) => {
                    if let Err(error) = result {
                        refuse(&mut client, &format!("{error:#}")).await;
                    }
                }
            }
        });
    }
}

async fn switch_serve(client: &mut TcpStream, upstream: u16) -> Result<()> {
    if upstream != 0 {
        let mut chained = TcpStream::connect((Ipv4Addr::LOCALHOST, upstream))
            .await
            .context("the exit proxy does not answer")?;
        let _ = tokio::io::copy_bidirectional(client, &mut chained).await;
        return Ok(());
    }
    let request = Request::read(client).await?;
    let (head, end, line_end) = (&request.head, request.end, request.line_end);
    let (method, target, authority) = request.target()?;
    let (host, port) = split_port(authority, if method == "CONNECT" { 443 } else { 80 })?;
    let host = host.trim_start_matches('[').trim_end_matches(']');
    let mut origin = tokio::time::timeout(CONNECT_TIMEOUT, TcpStream::connect((host, port)))
        .await
        .map_err(|_| anyhow!("timed out connecting to {host}:{port}"))?
        .with_context(|| format!("connecting to {host}:{port}"))?;
    if method == "CONNECT" {
        client
            .write_all(b"HTTP/1.1 200 Connection established\r\n\r\n")
            .await?;
    } else {
        let path = &target["http://".len() + authority.len()..];
        let path = if path.is_empty() { "/" } else { path };
        let line = format!("{method} {path} HTTP/1.1");
        let sent = async {
            origin.write_all(line.as_bytes()).await?;
            origin.write_all(&closing(&head[line_end..end])).await
        };
        if sent.await.is_err() {
            return Ok(());
        }
    }
    if origin.write_all(&head[end..]).await.is_ok() {
        let _ = tokio::io::copy_bidirectional(client, &mut origin).await;
    }
    Ok(())
}

#[unsafe(no_mangle)]
pub extern "C" fn glitch_wireguard_switch_start() -> u16 {
    if let Some((port, _)) = SWITCH.get() {
        return *port;
    }
    let bound = runtime().block_on(async {
        match TcpListener::bind((Ipv4Addr::LOCALHOST, SWITCH_PORT)).await {
            Ok(listener) => Ok(listener),
            Err(_) => TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await,
        }
    });
    let Some((listener, port)) = bound.ok().and_then(|listener| {
        let port = listener.local_addr().ok()?.port();
        Some((listener, port))
    }) else {
        return 0;
    };
    let (sender, receiver) = watch::channel(0);
    if SWITCH.set((port, sender)).is_err() {
        return SWITCH.get().map_or(0, |(port, _)| *port);
    }
    runtime().spawn(switch_accept(listener, receiver));
    port
}

#[unsafe(no_mangle)]
pub extern "C" fn glitch_wireguard_switch_set(upstream: u16) {
    if let Some((_, sender)) = SWITCH.get() {
        sender.send_replace(upstream);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn glitch_wireguard_public_key(private: *const u8, public: *mut u8) -> i32 {
    if private.is_null() || public.is_null() {
        return 0;
    }
    let mut secret = [0u8; 32];
    unsafe {
        std::ptr::copy_nonoverlapping(private, secret.as_mut_ptr(), 32);
        let key = PublicKey::from(&StaticSecret::from(secret));
        std::ptr::copy_nonoverlapping(key.as_bytes().as_ptr(), public, 32);
    }
    1
}

#[cfg(test)]
mod tests {
    use super::*;

    static SERIAL: Mutex<()> = Mutex::new(());
    const EXIT_KEY: [u8; 32] = [7; 32];
    const CLIENT_KEY: [u8; 32] = [9; 32];
    const VALID: &str = "[Interface]\nPrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\nAddress = fd00::2/128, 10.2.0.2/32\nDNS = example.lan, 10.2.0.1\nMTU = 1280\n\n[Peer]\n# note\nPublicKey = //////////////////////////////////////////8= # peer\nPresharedKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\nAllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = vpn.example:51820\nPersistentKeepalive = 25\n";

    fn encode(key: [u8; 32]) -> String {
        base64::engine::general_purpose::STANDARD.encode(key)
    }

    fn public(key: [u8; 32]) -> [u8; 32] {
        PublicKey::from(&StaticSecret::from(key)).to_bytes()
    }

    fn config(peer: [u8; 32], endpoint: SocketAddr) -> String {
        format!(
            "[Interface]\nPrivateKey = {}\nAddress = 10.77.0.2/32\nDNS = 10.77.0.1\n[Peer]\nPublicKey = {}\nAllowedIPs = 0.0.0.0/0\nEndpoint = {endpoint}\n",
            encode(CLIENT_KEY),
            encode(peer)
        )
    }

    fn body(size: usize) -> Vec<u8> {
        (0..size).map(|i| (i % 65536 % 251) as u8).collect()
    }

    fn ffi_start(config: &str) -> Result<(i64, u16), String> {
        let config = CString::new(config).unwrap();
        let (mut port, mut error) = (0u16, std::ptr::null_mut());
        let handle = unsafe { glitch_wireguard_start(config.as_ptr(), &mut port, &mut error) };
        if handle != 0 {
            return Ok((handle, port));
        }
        let message = unsafe { CStr::from_ptr(error) }
            .to_string_lossy()
            .into_owned();
        unsafe { glitch_wireguard_free(error) };
        Err(message)
    }

    fn ffi_status(handle: i64) -> Option<(i64, i64, u64, u64, Option<String>)> {
        let mut status = std::mem::MaybeUninit::<GlitchWireguardStatus>::uninit();
        if unsafe { glitch_wireguard_status(handle, status.as_mut_ptr()) } == 0 {
            return None;
        }
        let status = unsafe { status.assume_init() };
        let error = (!status.error.is_null()).then(|| {
            unsafe { CStr::from_ptr(status.error) }
                .to_string_lossy()
                .into_owned()
        });
        unsafe { glitch_wireguard_free(status.error) };
        Some((
            status.handshake_age_ms,
            status.packet_age_ms,
            status.rx_bytes,
            status.tx_bytes,
            error,
        ))
    }

    async fn server(size: usize) -> SocketAddr {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(async move {
            while let Ok((mut client, _)) = listener.accept().await {
                tokio::spawn(async move {
                    let mut head = Vec::new();
                    while !head.ends_with(b"\r\n\r\n") {
                        if client.read_buf(&mut head).await.unwrap_or(0) == 0 {
                            return;
                        }
                    }
                    let head = format!(
                        "HTTP/1.1 200 OK\r\nContent-Length: {size}\r\nConnection: close\r\n\r\n"
                    );
                    let _ = client.write_all(head.as_bytes()).await;
                    let chunk = body(65536);
                    let mut left = size;
                    while left > 0 {
                        let length = left.min(chunk.len());
                        if client.write_all(&chunk[..length]).await.is_err() {
                            return;
                        }
                        left -= length;
                    }
                });
            }
        });
        address
    }

    async fn exit(target: SocketAddr) -> (SocketAddr, CancellationToken) {
        let udp = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let address = udp.local_addr().unwrap();
        let stop = CancellationToken::new();
        let gateway = Ipv4Addr::new(10, 77, 0, 1);
        let (net, mut from_stack, to_stack) = stack(gateway, DEFAULT_MTU);
        let net = Arc::new(net);
        let mut tunn = Tunn::new(
            StaticSecret::from(EXIT_KEY),
            PublicKey::from(public(CLIENT_KEY)),
            None,
            None,
            0,
            None,
        );
        let stopped = stop.clone();
        tokio::spawn(async move {
            let (mut datagram, mut out) = (vec![0u8; 65536], vec![0u8; 65536]);
            let mut tick = tokio::time::interval(Duration::from_millis(250));
            let mut peer = None;
            loop {
                tokio::select! {
                    _ = stopped.cancelled() => break,
                    Some(packet) = from_stack.recv() => {
                        if let (Some(peer), TunnResult::WriteToNetwork(bytes)) = (peer, tunn.encapsulate(&packet, &mut out)) {
                            let _ = udp.send_to(bytes, peer).await;
                        }
                    }
                    Ok((length, from)) = udp.recv_from(&mut datagram) => {
                        let mut input = &datagram[..length];
                        loop {
                            match tunn.decapsulate(None, input, &mut out) {
                                TunnResult::WriteToNetwork(bytes) => {
                                    peer = Some(from);
                                    let _ = udp.send_to(bytes, from).await;
                                    input = &[];
                                    continue;
                                }
                                TunnResult::WriteToTunnelV4(packet, _) => {
                                    peer = Some(from);
                                    let _ = to_stack.try_send(packet.to_vec());
                                }
                                _ => {}
                            }
                            break;
                        }
                    }
                    _ = tick.tick() => {
                        if let (Some(peer), TunnResult::WriteToNetwork(bytes)) = (peer, tunn.update_timers(&mut out)) {
                            let _ = udp.send_to(bytes, peer).await;
                        }
                    }
                }
            }
        });
        for _ in 0..16 {
            let (net, stopped) = (net.clone(), stop.clone());
            tokio::spawn(async move {
                let mut listener = net.tcp_bind((gateway, 80).into()).await.unwrap();
                loop {
                    let mut inner = tokio::select! {
                        _ = stopped.cancelled() => break,
                        accepted = listener.accept() => accepted.unwrap().0,
                    };
                    let stopped = stopped.clone();
                    tokio::spawn(async move {
                        let Ok(mut outer) = TcpStream::connect(target).await else {
                            return;
                        };
                        tokio::select! {
                            _ = stopped.cancelled() => {}
                            _ = tokio::io::copy_bidirectional(&mut inner, &mut outer) => {}
                        }
                    });
                }
            });
        }
        let stopped = stop.clone();
        tokio::spawn(async move {
            let dns = net.udp_bind((gateway, 53).into()).await.unwrap();
            let mut query = [0u8; 512];
            loop {
                let (length, from) = tokio::select! {
                    _ = stopped.cancelled() => break,
                    received = dns.recv_from(&mut query) => received.unwrap(),
                };
                let mut reply = query[..length].to_vec();
                reply[2] |= 0x80;
                reply[7] = 1;
                reply.extend_from_slice(&[0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 10, 77, 0, 1]);
                let _ = dns.send_to(&reply, from).await;
            }
        });
        (address, stop)
    }

    async fn fetch(port: u16, request: &str) -> Vec<u8> {
        let mut stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        stream.write_all(request.as_bytes()).await.unwrap();
        let mut response = Vec::new();
        let _ = stream.read_to_end(&mut response).await;
        response
    }

    #[test]
    fn parses_provider_config() {
        let parsed = parse(VALID).unwrap();
        assert_eq!(parsed.private_key, [0; 32]);
        assert_eq!(parsed.public_key, [255; 32]);
        assert_eq!(parsed.preshared_key, Some([0; 32]));
        assert_eq!(parsed.address, Ipv4Addr::new(10, 2, 0, 2));
        assert_eq!(parsed.dns, Ipv4Addr::new(10, 2, 0, 1));
        assert_eq!(parsed.mtu, 1280);
        assert_eq!(parsed.endpoint, "vpn.example:51820");
        assert_eq!(parsed.keepalive, Some(25));

        let minimal = VALID
            .replace("DNS = example.lan, 10.2.0.1\n", "")
            .replace("MTU = 1280\n", "")
            .replace("PersistentKeepalive = 25\n", "PersistentKeepalive = off\n")
            .replace(
                "PresharedKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\n",
                "",
            )
            .replace(
                "fd00::2/128, 10.2.0.2/32",
                "fd00::2/128\nAddress = 10.2.0.2/32",
            );
        let parsed = parse(&minimal).unwrap();
        assert_eq!(parsed.dns, DEFAULT_DNS);
        assert_eq!(parsed.mtu, DEFAULT_MTU);
        assert_eq!((parsed.keepalive, parsed.preshared_key), (None, None));
        assert_eq!(parsed.address, Ipv4Addr::new(10, 2, 0, 2));
    }

    #[test]
    fn check_reports_parse_errors() {
        let check = |config: &str| {
            let config = CString::new(config).unwrap();
            let error = unsafe { glitch_wireguard_check(config.as_ptr()) };
            if error.is_null() {
                return None;
            }
            let message = unsafe { CStr::from_ptr(error) }
                .to_string_lossy()
                .into_owned();
            unsafe { glitch_wireguard_free(error) };
            Some(message)
        };
        assert_eq!(check(VALID), None);
        assert!(check("hello")
            .unwrap()
            .contains("not a WireGuard configuration"));
    }

    #[test]
    fn explains_invalid_config() {
        let error = |from: &str, to: &str| parse(&VALID.replace(from, to)).unwrap_err().to_string();
        assert!(parse("hello")
            .unwrap_err()
            .to_string()
            .contains("not a WireGuard configuration"));
        assert_eq!(
            error("PrivateKey = AAAA", "PrivateKey = AAA"),
            "PrivateKey is not a 32-byte base64 key"
        );
        assert_eq!(
            error(
                "PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\n",
                ""
            ),
            "missing PrivateKey in [Interface]"
        );
        assert_eq!(
            error(
                "PublicKey = //////////////////////////////////////////8= # peer\n",
                ""
            ),
            "missing PublicKey in [Peer]"
        );
        assert_eq!(
            error("Address = fd00::2/128, 10.2.0.2/32\n", ""),
            "missing Address in [Interface]"
        );
        assert!(error(", 10.2.0.2/32", "").contains("no IPv4 address"));
        assert_eq!(
            error("Endpoint = vpn.example:51820\n", ""),
            "missing Endpoint in [Peer]"
        );
        assert_eq!(
            error("vpn.example:51820", "vpn.example"),
            "Endpoint must be host:port: vpn.example"
        );
        assert_eq!(error("MTU = 1280", "MTU = big"), "MTU is not a number: big");
        assert!(error("MTU = 1280", "MTU = 100").contains("between 576 and 1500"));
        assert!(error("= 25", "= often").contains("PersistentKeepalive is not a number"));
        assert_eq!(
            parse(&format!("{VALID}[Peer]\n")).unwrap_err().to_string(),
            "only one [Peer] is supported"
        );
        assert_eq!(
            ffi_start("hello").unwrap_err(),
            parse("hello").unwrap_err().to_string()
        );
    }

    #[test]
    fn reads_dns_answer_behind_cname() {
        let mut message = dns_query(7, "a.example", DNS_A).unwrap();
        message[2] = 0x81;
        message[7] = 2;
        message.extend_from_slice(&[0xc0, 12, 0, 5, 0, 1, 0, 0, 0, 9, 0, 2, 0xc0, 12]);
        message.extend_from_slice(&[0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 9, 0, 4, 1, 2, 3, 4]);
        assert_eq!(
            dns_answer(&message, 7, DNS_A),
            Some((Ipv4Addr::new(1, 2, 3, 4), 9))
        );
        assert!(dns_answer(&message, 7, DNS_AAAA).is_none());
        assert!(dns_answer(&message, 8, DNS_A).is_none());
        assert!(dns_answer(&message[..20], 7, DNS_A).is_none());
    }

    #[test]
    fn fetches_through_the_tunnel() {
        let _serial = SERIAL.lock();
        let size = 3 * 1024 * 1024 + 17;
        let (endpoint, exit_stop) = runtime().block_on(async { exit(server(size).await).await });
        let (handle, port) = ffi_start(&config(public(EXIT_KEY), endpoint)).unwrap();
        runtime().block_on(async {
            let expected = body(size);
            let plain = fetch(
                port,
                "GET http://files.test/a HTTP/1.1\r\nHost: files.test\r\n\r\n",
            )
            .await;
            assert!(plain.starts_with(b"HTTP/1.1 200 OK"));
            assert!(plain.ends_with(&expected));
            let connect =
                "CONNECT 10.77.0.1:80 HTTP/1.1\r\nHost: 10.77.0.1:80\r\n\r\nGET / HTTP/1.1\r\n\r\n";
            let fetches = (0..8).map(|_| tokio::spawn(fetch(port, connect)));
            for response in fetches.collect::<Vec<_>>() {
                let response = response.await.unwrap();
                assert!(response
                    .starts_with(b"HTTP/1.1 200 Connection established\r\n\r\nHTTP/1.1 200 OK"));
                assert!(response.ends_with(&expected));
            }
            let refused = fetch(port, "GET http://[::1]/ HTTP/1.1\r\n\r\n").await;
            assert!(
                String::from_utf8_lossy(&refused).contains("IPv6 destinations are not supported")
            );
        });
        let (handshake, packet, rx, tx, error) = ffi_status(handle).unwrap();
        assert!(handshake >= 0 && packet >= 0, "{handshake} {packet}");
        assert!(rx as usize > size && tx > 0, "{rx} {tx}");
        assert_eq!(error, None);
        assert_eq!(glitch_wireguard_stop(handle), 1);
        assert_eq!(glitch_wireguard_stop(handle), 0);
        assert!(ffi_status(handle).is_none());
        exit_stop.cancel();
    }

    async fn keep_alive_server() -> SocketAddr {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(async move {
            while let Ok((mut client, _)) = listener.accept().await {
                tokio::spawn(async move {
                    loop {
                        let mut head = Vec::new();
                        while !head.ends_with(b"\r\n\r\n") {
                            if client.read_buf(&mut head).await.unwrap_or(0) == 0 {
                                return;
                            }
                        }
                        let close = String::from_utf8_lossy(&head)
                            .to_ascii_lowercase()
                            .contains("connection: close");
                        let reply =
                            format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n", head.len());
                        let _ = client.write_all(reply.as_bytes()).await;
                        let _ = client.write_all(&head).await;
                        if close {
                            return;
                        }
                    }
                });
            }
        });
        address
    }

    #[test]
    fn closes_plain_requests_and_keeps_this_device_direct() {
        let _serial = SERIAL.lock();
        let unreachable = config(public(EXIT_KEY), "127.0.0.1:9".parse().unwrap());
        let (handle, port) = ffi_start(&unreachable).unwrap();
        runtime().block_on(async {
            let origin = keep_alive_server().await;
            let request = format!(
                "GET http://{origin}/first HTTP/1.1\r\nHost: {origin}\r\nProxy-Connection: keep-alive\r\nConnection: keep-alive\r\n\r\nGET http://other.test/second HTTP/1.1\r\nHost: other.test\r\n\r\n"
            );
            let response = tokio::time::timeout(Duration::from_secs(5), fetch(port, &request))
                .await
                .expect("the proxy connection ends after one request");
            let text = String::from_utf8_lossy(&response).to_ascii_lowercase();
            assert!(text.starts_with("http/1.1 200 ok"), "{text}");
            assert!(text.contains("get /first http/1.1\r\n"), "{text}");
            assert!(text.contains("connection: close"), "{text}");
            assert!(!text.contains("keep-alive"), "{text}");
            assert_eq!(text.matches("http/1.1 200 ok").count(), 1, "{text}");

            let mut idle = Vec::new();
            for _ in 0..MAX_CONNECTIONS {
                idle.push(TcpStream::connect(("127.0.0.1", port)).await.unwrap());
            }
            tokio::time::sleep(Duration::from_millis(200)).await;
            let single = format!("GET http://{origin}/ HTTP/1.1\r\nHost: {origin}\r\n\r\n");
            assert!(fetch(port, &single).await.is_empty());
            drop(idle);
            tokio::time::sleep(Duration::from_millis(200)).await;
            assert!(fetch(port, &single).await.starts_with(b"HTTP/1.1 200 OK"));
        });
        assert_eq!(glitch_wireguard_stop(handle), 1);
    }

    async fn switch(upstream: u16) -> (u16, watch::Sender<u16>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let (sender, receiver) = watch::channel(upstream);
        tokio::spawn(switch_accept(listener, receiver));
        (port, sender)
    }

    async fn within<T>(future: impl std::future::Future<Output = T>) -> T {
        tokio::time::timeout(Duration::from_secs(10), future)
            .await
            .expect("the switch answers in time")
    }

    #[test]
    fn switch_goes_direct_without_an_upstream() {
        runtime().block_on(async {
            let origin = keep_alive_server().await;
            let (port, _sender) = switch(0).await;
            let plain = format!("GET http://{origin}/plain HTTP/1.1\r\nHost: {origin}\r\n\r\n");
            let text = String::from_utf8_lossy(&within(fetch(port, &plain)).await).to_string();
            assert!(text.starts_with("HTTP/1.1 200 OK"), "{text}");
            assert!(text.contains("GET /plain HTTP/1.1\r\n"), "{text}");
            assert!(text.contains("Connection: close"), "{text}");

            let tunnel = format!(
                "CONNECT {origin} HTTP/1.1\r\n\r\nGET /inner HTTP/1.1\r\nConnection: close\r\n\r\n"
            );
            let text = String::from_utf8_lossy(&within(fetch(port, &tunnel)).await).to_string();
            assert!(
                text.starts_with("HTTP/1.1 200 Connection established"),
                "{text}"
            );
            assert!(text.contains("GET /inner HTTP/1.1\r\n"), "{text}");
        });
    }

    #[test]
    fn switch_chains_to_the_upstream_and_closes_it_on_change() {
        runtime().block_on(async {
            let upstream = keep_alive_server().await;
            let (port, sender) = switch(upstream.port()).await;
            let mut held = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            held.write_all(b"CONNECT example.test:443 HTTP/1.1\r\n\r\n")
                .await
                .unwrap();
            let mut seen = Vec::new();
            while !String::from_utf8_lossy(&seen).contains("CONNECT example.test:443") {
                assert_ne!(within(held.read_buf(&mut seen)).await.unwrap(), 0);
            }

            sender.send_replace(0);
            let mut rest = Vec::new();
            let _ = within(held.read_to_end(&mut rest)).await;

            let origin = keep_alive_server().await;
            let plain = format!("GET http://{origin}/after HTTP/1.1\r\nHost: {origin}\r\n\r\n");
            let text = String::from_utf8_lossy(&within(fetch(port, &plain)).await).to_string();
            assert!(text.contains("GET /after HTTP/1.1\r\n"), "{text}");
        });
    }

    #[test]
    fn switch_fails_closed_when_the_upstream_is_gone() {
        runtime().block_on(async {
            let origin = keep_alive_server().await;
            let gone = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let closed = gone.local_addr().unwrap().port();
            drop(gone);
            let (port, _sender) = switch(closed).await;
            let plain = format!("GET http://{origin}/leak HTTP/1.1\r\nHost: {origin}\r\n\r\n");
            let text = String::from_utf8_lossy(&within(fetch(port, &plain)).await).to_string();
            assert!(!text.contains("200 OK"), "{text}");
            assert!(!text.contains("/leak"), "{text}");
        });
    }

    #[test]
    fn switch_starts_once_over_the_c_abi() {
        let port = glitch_wireguard_switch_start();
        assert_ne!(port, 0);
        assert_eq!(glitch_wireguard_switch_start(), port);
        runtime().block_on(async {
            let origin = keep_alive_server().await;
            let plain = format!(
                "GET http://{origin}/abi HTTP/1.1\r\nHost: {origin}\r\nConnection: close\r\n\r\n"
            );
            glitch_wireguard_switch_set(origin.port());
            let text = String::from_utf8_lossy(&within(fetch(port, &plain)).await).to_string();
            assert!(text.contains(&format!("GET http://{origin}/abi")), "{text}");
            glitch_wireguard_switch_set(0);
            let text = String::from_utf8_lossy(&within(fetch(port, &plain)).await).to_string();
            assert!(text.contains("GET /abi HTTP/1.1\r\n"), "{text}");
        });
    }

    #[test]
    fn keeps_routes_and_derives_public_keys() {
        let name = CString::new("node:집").unwrap();
        unsafe {
            assert_eq!(glitch_wireguard_route_get(name.as_ptr()), 0);
            glitch_wireguard_route_set(name.as_ptr(), 4321);
            assert_eq!(glitch_wireguard_route_get(name.as_ptr()), 4321);
            glitch_wireguard_route_set(name.as_ptr(), 0);
            assert_eq!(glitch_wireguard_route_get(name.as_ptr()), 0);
            let mut out = [0u8; 32];
            assert_eq!(
                glitch_wireguard_public_key(CLIENT_KEY.as_ptr(), out.as_mut_ptr()),
                1
            );
            assert_eq!(out, public(CLIENT_KEY));
        }
    }

    #[test]
    fn refuses_without_handshake() {
        let _serial = SERIAL.lock();
        let (endpoint, exit_stop) = runtime().block_on(async { exit(server(1).await).await });
        let (handle, port) = ffi_start(&config(public([3; 32]), endpoint)).unwrap();
        let started = Instant::now();
        let response = runtime().block_on(fetch(port, "CONNECT example.com:443 HTTP/1.1\r\n\r\n"));
        let response = String::from_utf8_lossy(&response);
        assert!(
            started.elapsed() < Duration::from_secs(7),
            "{:?}",
            started.elapsed()
        );
        assert!(
            response.starts_with("HTTP/1.1 502 Bad Gateway"),
            "{response}"
        );
        assert!(response.contains(NO_HANDSHAKE), "{response}");
        assert_eq!(ffi_status(handle).unwrap().0, -1);
        glitch_wireguard_stop(handle);
        exit_stop.cancel();
    }

    fn interrupted(interrupt: impl FnOnce(i64, &CancellationToken), limit: Duration) -> u16 {
        let (endpoint, exit_stop) =
            runtime().block_on(async { exit(server(usize::MAX / 2).await).await });
        let (handle, port) = ffi_start(&config(public(EXIT_KEY), endpoint)).unwrap();
        let mut stream = runtime().block_on(async {
            let mut stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            stream
                .write_all(b"GET http://10.77.0.1/ HTTP/1.1\r\n\r\n")
                .await
                .unwrap();
            stream.read_exact(&mut vec![0u8; 256 * 1024]).await.unwrap();
            stream
        });
        interrupt(handle, &exit_stop);
        runtime().block_on(async {
            let mut sink = vec![0u8; 65536];
            let drained = async { while stream.read(&mut sink).await.is_ok_and(|n| n > 0) {} };
            tokio::time::timeout(limit, drained)
                .await
                .expect("transfer was not cut");
        });
        glitch_wireguard_stop(handle);
        exit_stop.cancel();
        port
    }

    #[test]
    fn stops_during_a_transfer() {
        let _serial = SERIAL.lock();
        let port = interrupted(
            |handle, _| assert_eq!(glitch_wireguard_stop(handle), 1),
            Duration::from_secs(2),
        );
        runtime().block_on(async {
            tokio::time::sleep(Duration::from_millis(200)).await;
            assert!(TcpStream::connect(("127.0.0.1", port)).await.is_err());
        });
    }

    #[test]
    fn cuts_a_transfer_when_the_exit_node_goes_silent() {
        let _serial = SERIAL.lock();
        let started = Instant::now();
        interrupted(
            |_, exit_stop| exit_stop.cancel(),
            STALL_AFTER + Duration::from_secs(4),
        );
        assert!(started.elapsed() > PROBE_AFTER);
    }

    #[test]
    fn starts_and_stops_without_leaks() {
        let _serial = SERIAL.lock();
        let unreachable = config(public(EXIT_KEY), "127.0.0.1:9".parse().unwrap());
        let alive = || runtime().metrics().num_alive_tasks();
        std::thread::sleep(Duration::from_millis(500));
        let before = alive();
        let mut ports = Vec::new();
        for round in 0..50 {
            let (first, port) = ffi_start(&unreachable).unwrap();
            let (second, other) = ffi_start(&unreachable).unwrap();
            assert!(first != second && port != other);
            if round % 10 == 0 {
                let idle = runtime()
                    .block_on(TcpStream::connect(("127.0.0.1", port)))
                    .unwrap();
                std::mem::forget(idle);
            }
            assert_eq!(ffi_status(first).unwrap().0, -1);
            assert_eq!(glitch_wireguard_stop(first), 1);
            assert_eq!(glitch_wireguard_stop(second), 1);
            ports.push(port);
        }
        let deadline = Instant::now() + Duration::from_secs(5);
        while alive() > before && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(
            alive() <= before,
            "{} tasks alive, {before} before",
            alive()
        );
        assert!(TUNNELS.lock().is_empty());
        runtime().block_on(async {
            for port in ports {
                assert!(TcpStream::connect(("127.0.0.1", port)).await.is_err());
            }
        });
    }
}
