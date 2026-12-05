use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashMap, VecDeque};
use std::io::{self, ErrorKind};
use std::sync::{
    atomic::{AtomicU64, Ordering},
    Arc,
};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::tcp::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::TcpStream;
use tokio::sync::{Mutex, Notify};
use tokio::time::{sleep, timeout};

const MODE_PROBE: u8 = 0;
const MODE_UPLOAD: u8 = 1;
const MODE_DOWNLOAD: u8 = 2;
const MODE_BATCH: u8 = 3;
const MODE_ACK: u8 = 4;
const STATUS_OK: u8 = 0;
const STATUS_ERROR: u8 = 1;
const STATUS_DATA: u8 = 2;
const HEADER_LEN: usize = 29;
const MAX_FRAME_PAYLOAD: usize = 524_288;
const DOWNLOAD_CHUNK: usize = 65_536;
const MAX_DOWNLOAD_BUFFER: usize = 2 * 1024 * 1024;
const MAX_UPLOAD_PENDING_BYTES: usize = 4 * 1024 * 1024;
const MAX_UPLOAD_PENDING_FRAMES: usize = 64;
const MAX_UPLOAD_SEQUENCE_GAP: u64 = 64;
const IDLE_TIMEOUT: Duration = Duration::from_secs(120);
// Long-polling evita que um download ocioso seja interpretado pelo cliente
// como fim da sessão. O BHTTP do aplicativo usa um timeout menor que 30s;
// responder em 10s mantém o request vivo sem esperar o cliente reconectar.
const DOWNLOAD_POLL_TIMEOUT: Duration = Duration::from_secs(10);
const HTTP_HEADER_LIMIT: usize = 8 * 1024;
const HTTP_HEADER_TIMEOUT: Duration = Duration::from_secs(3);
const SSH_CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
const BHTTP_UPGRADE_RESPONSE: &[u8] = b"HTTP/1.1 101 BHTTP\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\nKeep-Alive: timeout=120, max=100000\r\n\r\nHTTP/1.1 200 BHTTP\r\nConnection: keep-alive\r\nKeep-Alive: timeout=120, max=100000\r\n\r\n";

#[derive(Clone)]
pub struct BhttpServer {
    inner: Arc<ServerState>,
    target_addr: Arc<str>,
}

struct ServerState {
    sessions: Mutex<HashMap<[u8; 16], Arc<Session>>>,
}

struct TargetState {
    started: bool,
    error: Option<String>,
    writer: Option<Arc<Mutex<OwnedWriteHalf>>>,
    reader_abort: Option<tokio::task::AbortHandle>,
}

#[derive(Default)]
struct UploadState {
    next_seq: u64,
    pending_bytes: usize,
    pending: BTreeMap<u64, Vec<u8>>,
}

#[derive(Default)]
struct DownloadBuffer {
    bytes: VecDeque<u8>,
    eof: bool,
    banner_delivered: bool,
}

#[derive(Default)]
struct DownloadSlots {
    next_seq: u64,
    acked_seq: Option<u64>,
    closed: bool,
    frames: BTreeMap<u64, Vec<u8>>,
}

struct Session {
    sid: [u8; 16],
    active_connections: AtomicU64,
    target: Mutex<TargetState>,
    upload: Mutex<UploadState>,
    download_buffer: Mutex<DownloadBuffer>,
    download_slots: Mutex<DownloadSlots>,
    data_ready: Notify,
    space_ready: Notify,
    slot_ready: Notify,
    last_seen: AtomicU64,
}

struct ActiveSessionGuard {
    session: Arc<Session>,
}

impl Drop for ActiveSessionGuard {
    fn drop(&mut self) {
        self.session
            .active_connections
            .fetch_sub(1, Ordering::Release);
    }
}

struct Frame {
    mode: u8,
    sid: [u8; 16],
    seq: u64,
    length_hint: u32,
    payload: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BhttpRoute {
    None,
    Raw,
    HttpUpgrade { header_len: usize },
}

impl BhttpServer {
    pub fn new(target_addr: impl Into<String>) -> Self {
        Self {
            inner: Arc::new(ServerState {
                sessions: Mutex::new(HashMap::new()),
            }),
            target_addr: Arc::from(target_addr.into()),
        }
    }

    async fn get_or_create_session(&self, sid: [u8; 16]) -> Arc<Session> {
        let mut sessions = self.inner.sessions.lock().await;
        sessions
            .entry(sid)
            .or_insert_with(|| Arc::new(Session::new(sid)))
            .clone()
    }

    async fn acquire_session(&self, sid: [u8; 16]) -> ActiveSessionGuard {
        let mut sessions = self.inner.sessions.lock().await;
        let session = sessions
            .entry(sid)
            .or_insert_with(|| Arc::new(Session::new(sid)))
            .clone();
        session.active_connections.fetch_add(1, Ordering::AcqRel);
        session.touch();
        ActiveSessionGuard { session }
    }

    pub async fn has_session(&self, sid: &[u8; 16]) -> bool {
        self.inner.sessions.lock().await.contains_key(sid)
    }

    pub async fn cleanup_loop(self) {
        loop {
            sleep(Duration::from_secs(30)).await;
            let now = unix_seconds();
            let stale = {
                let mut sessions = self.inner.sessions.lock().await;
                let keys: Vec<_> = sessions
                    .iter()
                    .filter_map(|(sid, session)| {
                        (session.active_connections.load(Ordering::Acquire) == 0
                            && now.saturating_sub(session.last_seen.load(Ordering::Relaxed))
                                >= IDLE_TIMEOUT.as_secs())
                        .then_some(*sid)
                    })
                    .collect();
                keys.into_iter()
                    .filter_map(|sid| {
                        let stale = sessions.get(&sid).is_some_and(|session| {
                            session.active_connections.load(Ordering::Acquire) == 0
                                && now.saturating_sub(session.last_seen.load(Ordering::Relaxed))
                                    >= IDLE_TIMEOUT.as_secs()
                        });
                        stale.then(|| sessions.remove(&sid)).flatten()
                    })
                    .collect::<Vec<_>>()
            };
            for session in stale {
                session.close().await;
            }
        }
    }
}

impl Session {
    fn new(sid: [u8; 16]) -> Self {
        Self {
            sid,
            active_connections: AtomicU64::new(0),
            target: Mutex::new(TargetState {
                started: false,
                error: None,
                writer: None,
                reader_abort: None,
            }),
            upload: Mutex::new(UploadState::default()),
            download_buffer: Mutex::new(DownloadBuffer::default()),
            download_slots: Mutex::new(DownloadSlots::default()),
            data_ready: Notify::new(),
            space_ready: Notify::new(),
            slot_ready: Notify::new(),
            last_seen: AtomicU64::new(unix_seconds()),
        }
    }

    fn touch(&self) {
        self.last_seen.store(unix_seconds(), Ordering::Relaxed);
    }

    async fn push_download_data(&self, data: &[u8]) {
        let mut offset = 0;
        while offset < data.len() {
            let notified = self.space_ready.notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            let mut buffer = self.download_buffer.lock().await;
            if buffer.eof {
                return;
            }
            let available = MAX_DOWNLOAD_BUFFER.saturating_sub(buffer.bytes.len());
            if available == 0 {
                drop(buffer);
                notified.await;
                continue;
            }
            let count = available.min(data.len() - offset);
            buffer.bytes.extend(&data[offset..offset + count]);
            offset += count;
            drop(buffer);
            self.touch();
            self.data_ready.notify_waiters();
        }
    }

    async fn fail_target(&self, error: &io::Error) {
        let (writer, reader_abort) = {
            let mut target = self.target.lock().await;
            target.started = true;
            target.error = Some(error.to_string());
            (target.writer.take(), target.reader_abort.take())
        };
        if let Some(abort) = reader_abort {
            abort.abort();
        }
        if let Some(writer) = writer {
            let _ = writer.lock().await.shutdown().await;
        }
        self.mark_target_eof().await;
    }

    async fn ensure_target(
        self: &Arc<Self>,
        target_addr: &str,
    ) -> io::Result<Arc<Mutex<OwnedWriteHalf>>> {
        let mut target = self.target.lock().await;
        if let Some(writer) = &target.writer {
            return Ok(writer.clone());
        }
        if target.started {
            return Err(io::Error::new(
                ErrorKind::ConnectionRefused,
                target
                    .error
                    .clone()
                    .unwrap_or_else(|| "BHTTP SSH target unavailable".to_string()),
            ));
        }
        target.started = true;

        let connected = timeout(SSH_CONNECT_TIMEOUT, TcpStream::connect(target_addr)).await;
        let stream = match connected {
            Ok(Ok(stream)) => stream,
            Ok(Err(error)) => {
                target.started = false;
                target.error = Some(error.to_string());
                return Err(error);
            }
            Err(_) => {
                let error =
                    io::Error::new(ErrorKind::TimedOut, "timeout connecting BHTTP SSH target");
                target.started = false;
                target.error = Some(error.to_string());
                return Err(error);
            }
        };
        // O relay BHTTP é persistente e transporta tanto tráfego interativo
        // quanto transferências grandes; aplique os buffers/keepalive comuns
        // antes de separar o socket em reader e writer.
        crate::relay::tune_tcp_stream(&stream);
        target.error = None;
        let (reader, writer) = stream.into_split();
        let writer = Arc::new(Mutex::new(writer));
        let weak = Arc::downgrade(self);
        let reader_task = tokio::spawn(async move {
            read_ssh_target(reader, weak).await;
        });
        target.reader_abort = Some(reader_task.abort_handle());
        target.writer = Some(writer.clone());
        Ok(writer)
    }

    async fn write_upload(
        self: &Arc<Self>,
        seq: u64,
        payload: Vec<u8>,
        target_addr: &str,
    ) -> io::Result<()> {
        let writer = self.ensure_target(target_addr).await?;
        let mut upload = self.upload.lock().await;
        if seq < upload.next_seq {
            return Ok(());
        }
        // Alguns clientes usam o frame UPLOAD seq=0 vazio apenas para
        // registrar a sessão e iniciam os dados em seq=1. Como o registro é
        // tratado fora de write_upload, aceite essa convenção sem bloquear a
        // fila esperando um payload seq=0 que nunca virá. A convenção antiga,
        // com dados iniciando em seq=0, continua válida.
        if upload.next_seq == 0 && seq == 1 && upload.pending.is_empty() {
            upload.next_seq = 1;
        }
        if seq.saturating_sub(upload.next_seq) > MAX_UPLOAD_SEQUENCE_GAP {
            return Err(io::Error::new(
                ErrorKind::InvalidData,
                "BHTTP upload sequence gap too large",
            ));
        }
        if !upload.pending.contains_key(&seq) {
            let is_next = seq == upload.next_seq;
            if !is_next
                && (upload.pending.len() >= MAX_UPLOAD_PENDING_FRAMES
                    || upload.pending_bytes.saturating_add(payload.len())
                        > MAX_UPLOAD_PENDING_BYTES)
            {
                return Err(io::Error::new(
                    ErrorKind::WouldBlock,
                    "BHTTP upload reorder buffer is full",
                ));
            }
            upload.pending_bytes += payload.len();
            upload.pending.insert(seq, payload);
        }
        loop {
            let next_seq = upload.next_seq;
            let Some(chunk) = upload.pending.remove(&next_seq) else {
                break;
            };
            upload.pending_bytes = upload.pending_bytes.saturating_sub(chunk.len());
            if !chunk.is_empty() {
                let result = {
                    let mut target_writer = writer.lock().await;
                    target_writer.write_all(&chunk).await
                };
                if let Err(error) = result {
                    self.fail_target(&error).await;
                    return Err(error);
                }
            }
            upload.next_seq = upload.next_seq.saturating_add(1);
            self.touch();
        }
        Ok(())
    }

    async fn take_download(&self, seq: u64, size: usize) -> Vec<u8> {
        let may_wait_for_banner = seq == 0;
        let deadline = Instant::now() + DOWNLOAD_POLL_TIMEOUT;
        loop {
            let notified = self.data_ready.notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            {
                let mut buffer = self.download_buffer.lock().await;
                if !buffer.banner_delivered && !may_wait_for_banner {
                    return Vec::new();
                }
                if !buffer.bytes.is_empty() {
                    let count = size.max(1).min(buffer.bytes.len());
                    let chunk: Vec<u8> = buffer.bytes.drain(..count).collect();
                    if !buffer.banner_delivered {
                        buffer.banner_delivered = true;
                    }
                    self.touch();
                    drop(buffer);
                    self.space_ready.notify_waiters();
                    return chunk;
                }
                // Depois que o banner inicial foi entregue, um buffer vazio é
                // apenas ausência temporária de dados, não EOF. Retornar aqui
                // fazia o cliente fechar/reabrir a conexão repetidamente.
                if buffer.eof {
                    return Vec::new();
                }
            }
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() || timeout(remaining, notified).await.is_err() {
                return Vec::new();
            }
        }
    }

    async fn take_download_nowait(&self, seq: u64, size: usize) -> Vec<u8> {
        let mut buffer = self.download_buffer.lock().await;
        if !buffer.banner_delivered && seq != 0 {
            return Vec::new();
        }
        if buffer.bytes.is_empty() {
            return Vec::new();
        }
        let count = size.max(1).min(buffer.bytes.len());
        let chunk: Vec<u8> = buffer.bytes.drain(..count).collect();
        if !buffer.banner_delivered {
            buffer.banner_delivered = true;
        }
        self.touch();
        drop(buffer);
        self.space_ready.notify_waiters();
        chunk
    }

    async fn take_download_slot(&self, seq: u64, size: usize) -> Vec<u8> {
        loop {
            let notified = self.slot_ready.notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            let mut slots = self.download_slots.lock().await;
            if slots.next_seq == 0 && seq == 1 && slots.frames.is_empty() {
                // Alguns clientes reservam seq=0 para registrar a sessão e
                // iniciam as requisições reais de download em seq=1.
                slots.next_seq = 1;
            }
            if seq > slots.next_seq {
                if slots.closed {
                    return Vec::new();
                }
                drop(slots);
                notified.await;
                continue;
            }
            if seq < slots.next_seq {
                return slots.frames.get(&seq).cloned().unwrap_or_default();
            }
            let chunk = self.take_download(seq, size).await;
            if !chunk.is_empty() {
                slots.frames.insert(seq, chunk.clone());
            }
            slots.next_seq = slots.next_seq.saturating_add(1);
            self.touch();
            drop(slots);
            self.slot_ready.notify_waiters();
            return chunk;
        }
    }

    async fn take_download_batch(&self, seq: u64, size: usize, count: usize) -> Vec<Vec<u8>> {
        loop {
            let notified = self.slot_ready.notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            let mut slots = self.download_slots.lock().await;
            if slots.next_seq == 0 && seq == 1 && slots.frames.is_empty() {
                // Mesma convenção do download unitário: seq=0 pode ser
                // reservado pelo cliente para registrar a sessão.
                slots.next_seq = 1;
            }
            if seq > slots.next_seq {
                if slots.closed {
                    return vec![Vec::new(); count];
                }
                drop(slots);
                notified.await;
                continue;
            }
            if seq < slots.next_seq {
                return (0..count)
                    .map(|offset| {
                        slots
                            .frames
                            .get(&seq.saturating_add(offset as u64))
                            .cloned()
                            .unwrap_or_default()
                    })
                    .collect();
            }
            let mut chunks = Vec::with_capacity(count);
            for offset in 0..count {
                let current_seq = seq.saturating_add(offset as u64);
                // Aguarda somente o primeiro bloco. Esperar o timeout em cada
                // um dos 32 slots pode travar o lote por vários minutos.
                let chunk = if offset == 0 {
                    self.take_download(current_seq, size).await
                } else {
                    self.take_download_nowait(current_seq, size).await
                };
                if !chunk.is_empty() {
                    slots.frames.insert(current_seq, chunk.clone());
                }
                chunks.push(chunk);
            }
            slots.next_seq = slots.next_seq.saturating_add(count as u64);
            self.touch();
            drop(slots);
            self.slot_ready.notify_waiters();
            return chunks;
        }
    }

    async fn acknowledge_download(&self, seq: u64) {
        let mut slots = self.download_slots.lock().await;
        if seq >= slots.next_seq {
            return;
        }
        if slots.acked_seq.is_some_and(|acked| seq <= acked) {
            return;
        }
        slots.acked_seq = Some(seq);
        let stale: Vec<u64> = slots
            .frames
            .range(..=seq)
            .map(|(number, _)| *number)
            .collect();
        for number in stale {
            slots.frames.remove(&number);
        }
        self.touch();
    }

    async fn mark_target_eof(&self) {
        self.download_buffer.lock().await.eof = true;
        self.download_slots.lock().await.closed = true;
        self.data_ready.notify_waiters();
        self.space_ready.notify_waiters();
        self.slot_ready.notify_waiters();
    }

    async fn close(&self) {
        let (writer, reader_abort) = {
            let mut target = self.target.lock().await;
            (target.writer.take(), target.reader_abort.take())
        };
        if let Some(abort) = reader_abort {
            abort.abort();
        }
        if let Some(writer) = writer {
            let _ = writer.lock().await.shutdown().await;
        }
        self.mark_target_eof().await;
    }
}

async fn read_ssh_target(mut reader: OwnedReadHalf, session: std::sync::Weak<Session>) {
    let mut buffer = vec![0u8; 65_536];
    loop {
        match reader.read(&mut buffer).await {
            Ok(0) | Err(_) => break,
            Ok(length) => {
                let Some(session) = session.upgrade() else {
                    return;
                };
                session.push_download_data(&buffer[..length]).await;
            }
        }
    }
    if let Some(session) = session.upgrade() {
        session.mark_target_eof().await;
    }
}

/// Detects BHTTP frames which have a strong discriminator: the BHP1 probe,
/// the empty seq=0 session registration, or a SID already registered by this server.
pub async fn detect_confident(stream: &TcpStream, server: &BhttpServer) -> io::Result<BhttpRoute> {
    let Some(first) = peek_exact(stream, 1, Duration::from_millis(800)).await? else {
        return Ok(BhttpRoute::None);
    };
    match first[0] {
        MODE_PROBE => {
            let Some(frame) = peek_frame(stream, true).await? else {
                return Ok(BhttpRoute::None);
            };
            if frame.mode == MODE_PROBE && valid_probe(&frame) {
                Ok(BhttpRoute::Raw)
            } else {
                Ok(BhttpRoute::None)
            }
        }
        MODE_UPLOAD | MODE_DOWNLOAD | MODE_BATCH | MODE_ACK => {
            let Some(frame) = peek_frame(stream, false).await? else {
                return Ok(BhttpRoute::None);
            };
            if !valid_frame_shape(&frame) {
                return Ok(BhttpRoute::None);
            }
            if (frame.mode == MODE_UPLOAD && frame.seq == 0 && frame.payload.is_empty())
                || server.has_session(&frame.sid).await
            {
                Ok(BhttpRoute::Raw)
            } else {
                Ok(BhttpRoute::None)
            }
        }
        _ => Ok(BhttpRoute::None),
    }
}

/// Detects a structurally valid BHTTP frame after the HCR detector has had
/// priority. This also admits parallel download requests that race registration.
pub async fn detect_candidate(stream: &TcpStream) -> io::Result<BhttpRoute> {
    let Some(first) = peek_exact(stream, 1, Duration::from_millis(800)).await? else {
        return Ok(BhttpRoute::None);
    };
    if !(MODE_UPLOAD..=MODE_ACK).contains(&first[0]) {
        return Ok(BhttpRoute::None);
    }
    let Some(frame) = peek_frame(stream, false).await? else {
        return Ok(BhttpRoute::None);
    };
    Ok(if valid_frame_shape(&frame) {
        BhttpRoute::Raw
    } else {
        BhttpRoute::None
    })
}

/// BHTTP.py accepts arbitrary HTTP headers, but routing every HTTP/WebSocket
/// request to it would steal other option-7 protocols. Require a BHTTP marker.
pub async fn detect_marked_http_upgrade(stream: &TcpStream) -> io::Result<BhttpRoute> {
    let Some(header) = peek_http_header(stream).await? else {
        return Ok(BhttpRoute::None);
    };
    Ok(if has_bhttp_http_marker(&header) {
        BhttpRoute::HttpUpgrade {
            header_len: header.len(),
        }
    } else {
        BhttpRoute::None
    })
}

async fn peek_http_header(stream: &TcpStream) -> io::Result<Option<Vec<u8>>> {
    let deadline = Instant::now() + HTTP_HEADER_TIMEOUT;
    let mut buffer = vec![0u8; HTTP_HEADER_LIMIT];
    loop {
        let bytes = stream.peek(&mut buffer).await?;
        if bytes == 0 {
            return Ok(None);
        }
        let data = &buffer[..bytes];
        if let Some(end) = find_header_end(data) {
            return Ok(Some(data[..end].to_vec()));
        }
        if bytes >= HTTP_HEADER_LIMIT || Instant::now() >= deadline {
            return Ok(None);
        }
        sleep(Duration::from_millis(10)).await;
    }
}

fn has_bhttp_http_marker(header: &[u8]) -> bool {
    let Ok(text) = std::str::from_utf8(header) else {
        return false;
    };
    let mut lines = text.lines();
    let request_line = lines.next().unwrap_or_default();
    let path_marked = request_line
        .split_ascii_whitespace()
        .nth(1)
        .is_some_and(|path| {
            let path = path
                .split_once("://")
                .map_or(path, |(_, rest)| rest.find('/').map_or("/", |i| &rest[i..]));
            path.get(..6)
                .is_some_and(|prefix| prefix.eq_ignore_ascii_case("/bhttp"))
                && matches!(path.as_bytes().get(6), None | Some(b'/') | Some(b'?'))
        });
    let mut marker = path_marked;
    for line in lines {
        let Some((name, value)) = line.split_once(':') else {
            continue;
        };
        let name = name.trim();
        let value = value.trim();
        if (name.eq_ignore_ascii_case("X-BHTTP")
            || name.eq_ignore_ascii_case("X-AzPro-BHTTP")
            || name.eq_ignore_ascii_case("X-Protocol") && value.eq_ignore_ascii_case("bhttp"))
            && !value.is_empty()
        {
            marker = true;
        }
        if name.eq_ignore_ascii_case("Upgrade")
            && value
                .split(',')
                .any(|token| token.trim().eq_ignore_ascii_case("bhttp"))
        {
            marker = true;
        }
    }
    marker
}

fn find_header_end(data: &[u8]) -> Option<usize> {
    data.windows(4)
        .position(|window| window == b"\r\n\r\n")
        .map(|position| position + 4)
        .or_else(|| {
            data.windows(2)
                .position(|window| window == b"\n\n")
                .map(|position| position + 2)
        })
}

async fn peek_frame(stream: &TcpStream, include_payload: bool) -> io::Result<Option<Frame>> {
    let Some(header) = peek_exact(stream, HEADER_LEN, Duration::from_secs(2)).await? else {
        return Ok(None);
    };
    let mode = header[0];
    let mut sid = [0u8; 16];
    sid.copy_from_slice(&header[1..17]);
    let seq = u64::from_be_bytes(header[17..25].try_into().unwrap());
    let length_hint = u32::from_be_bytes(header[25..29].try_into().unwrap());
    let payload = if include_payload && mode != MODE_DOWNLOAD && mode != MODE_ACK {
        let length = length_hint as usize;
        if length > MAX_FRAME_PAYLOAD {
            return Ok(None);
        }
        let Some(bytes) = peek_exact(stream, HEADER_LEN + length, Duration::from_secs(3)).await?
        else {
            return Ok(None);
        };
        bytes[HEADER_LEN..].to_vec()
    } else {
        Vec::new()
    };
    Ok(Some(Frame {
        mode,
        sid,
        seq,
        length_hint,
        payload,
    }))
}

async fn peek_exact(
    stream: &TcpStream,
    size: usize,
    wait: Duration,
) -> io::Result<Option<Vec<u8>>> {
    let deadline = Instant::now() + wait;
    let mut buffer = vec![0u8; size];
    loop {
        let bytes = stream.peek(&mut buffer).await?;
        if bytes >= size {
            return Ok(Some(buffer));
        }
        if bytes == 0 || Instant::now() >= deadline {
            return Ok(None);
        }
        sleep(Duration::from_millis(10)).await;
    }
}

fn valid_frame_shape(frame: &Frame) -> bool {
    match frame.mode {
        MODE_UPLOAD => (frame.length_hint as usize) <= MAX_FRAME_PAYLOAD,
        MODE_DOWNLOAD | MODE_ACK => true,
        MODE_BATCH => (6..=MAX_FRAME_PAYLOAD as u32).contains(&frame.length_hint),
        _ => false,
    }
}

fn valid_probe(frame: &Frame) -> bool {
    if frame.payload.len() != frame.length_hint as usize {
        return false;
    }
    let clear = crypt(&frame.payload, &frame.sid, MODE_PROBE, frame.seq, false);
    if clear.len() < 10 || &clear[..4] != b"BHP1" || clear[4] != 1 {
        return false;
    }
    let submode = clear[5];
    let parameter = u32::from_be_bytes(clear[6..10].try_into().unwrap());
    if submode > MODE_ACK {
        return false;
    }
    let expected_size = if submode == MODE_UPLOAD && parameter >= 10 {
        parameter as usize
    } else {
        10
    };
    if clear.len() != expected_size {
        return false;
    }
    clear[10..]
        .iter()
        .enumerate()
        .all(|(offset, byte)| *byte == ((offset + 10).wrapping_mul(31) & 0xff) as u8)
}

/// Accepts a raw frame stream, or an explicitly marked BHTTP HTTP Upgrade.
pub async fn handle_connection(
    mut stream: TcpStream,
    server: &BhttpServer,
    http_header_len: Option<usize>,
) -> io::Result<()> {
    crate::relay::tune_tcp_stream(&stream);
    if let Some(header_len) = http_header_len {
        let mut header = vec![0u8; header_len];
        stream.read_exact(&mut header).await?;
        stream.write_all(BHTTP_UPGRADE_RESPONSE).await?;
        stream.flush().await?;
    }

    let mut pending = Vec::new();
    let mut active_sessions: HashMap<[u8; 16], ActiveSessionGuard> = HashMap::new();
    loop {
        let frame = match read_frame(&mut stream, &mut pending).await {
            Ok(frame) => frame,
            Err(error) if error.kind() == ErrorKind::UnexpectedEof => return Ok(()),
            Err(error) => return Err(error),
        };
        if frame.mode == MODE_PROBE {
            handle_probe(&mut stream, &frame).await?;
            return Ok(());
        }
        if !active_sessions.contains_key(&frame.sid) {
            active_sessions.insert(frame.sid, server.acquire_session(frame.sid).await);
        }
        let session = active_sessions
            .get(&frame.sid)
            .expect("BHTTP session guard inserted")
            .session
            .clone();
        session.touch();
        match frame.mode {
            MODE_UPLOAD => {
                let payload = crypt(&frame.payload, &frame.sid, MODE_UPLOAD, frame.seq, false);
                if frame.seq == 0 && payload.is_empty() {
                    match session.ensure_target(&server.target_addr).await {
                        Ok(_) => send_status(&mut stream, STATUS_OK, &[]).await?,
                        Err(_) => {
                            send_status(&mut stream, STATUS_ERROR, b"SSH target unavailable")
                                .await?
                        }
                    }
                } else {
                    match session
                        .write_upload(frame.seq, payload, &server.target_addr)
                        .await
                    {
                        Ok(()) => send_status(&mut stream, STATUS_OK, &[]).await?,
                        Err(_) => {
                            send_status(&mut stream, STATUS_ERROR, b"SSH upload failed").await?
                        }
                    }
                }
            }
            MODE_DOWNLOAD => {
                let requested_size = if frame.length_hint == 0 {
                    DOWNLOAD_CHUNK
                } else {
                    (frame.length_hint as usize).clamp(1, MAX_FRAME_PAYLOAD)
                };
                if session.ensure_target(&server.target_addr).await.is_err() {
                    send_status(&mut stream, STATUS_ERROR, b"SSH target unavailable").await?;
                    continue;
                }
                let data = session.take_download_slot(frame.seq, requested_size).await;
                send_download(&mut stream, &frame.sid, frame.seq, MODE_DOWNLOAD, &data).await?;
            }
            MODE_BATCH => {
                let clear = crypt(&frame.payload, &frame.sid, MODE_BATCH, frame.seq, false);
                if clear.len() != 6 {
                    send_status(&mut stream, STATUS_ERROR, b"invalid BHTTP batch request").await?;
                    continue;
                }
                let requested_size = u32::from_be_bytes(clear[..4].try_into().unwrap()) as usize;
                let requested_count = u16::from_be_bytes(clear[4..6].try_into().unwrap()) as usize;
                let chunk_size = requested_size.clamp(1, 524_284);
                let count = requested_count.clamp(1, 256);
                if session.ensure_target(&server.target_addr).await.is_err() {
                    send_status(&mut stream, STATUS_ERROR, b"SSH target unavailable").await?;
                    continue;
                }
                let chunks = session
                    .take_download_batch(frame.seq, chunk_size, count)
                    .await;
                for (offset, data) in chunks.iter().enumerate() {
                    let seq = frame.seq.saturating_add(offset as u64);
                    send_download(&mut stream, &frame.sid, seq, MODE_BATCH, data).await?;
                }
            }
            MODE_ACK => {
                session.acknowledge_download(frame.seq).await;
                send_status(&mut stream, STATUS_OK, &[]).await?;
            }
            _ => send_status(&mut stream, STATUS_ERROR, b"unsupported BHTTP mode").await?,
        }
    }
}

async fn read_frame(stream: &mut TcpStream, pending: &mut Vec<u8>) -> io::Result<Frame> {
    while pending.len() < HEADER_LEN {
        let mut chunk = [0u8; 4096];
        let read = stream.read(&mut chunk).await?;
        if read == 0 {
            return Err(io::Error::new(
                ErrorKind::UnexpectedEof,
                "BHTTP connection closed",
            ));
        }
        pending.extend_from_slice(&chunk[..read]);
    }
    let header: Vec<u8> = pending.drain(..HEADER_LEN).collect();
    let mode = header[0];
    let mut sid = [0u8; 16];
    sid.copy_from_slice(&header[1..17]);
    let seq = u64::from_be_bytes(header[17..25].try_into().unwrap());
    let length_hint = u32::from_be_bytes(header[25..29].try_into().unwrap());
    let payload_len = if mode == MODE_DOWNLOAD || mode == MODE_ACK {
        0
    } else {
        let length = length_hint as usize;
        if length > MAX_FRAME_PAYLOAD {
            return Err(io::Error::new(
                ErrorKind::InvalidData,
                "BHTTP payload too large",
            ));
        }
        length
    };
    // Reutiliza um buffer temporário na pilha durante a leitura do payload.
    // Alocar um Vec novo em cada iteração gerava alocações repetidas em frames
    // grandes ou fragmentados, sem necessidade: o destino final continua sendo
    // `pending`, que preserva também bytes de frames seguintes já recebidos.
    let mut chunk = [0u8; 65_536];
    while pending.len() < payload_len {
        let capacity = (payload_len - pending.len()).max(4096).min(chunk.len());
        let read = stream.read(&mut chunk[..capacity]).await?;
        if read == 0 {
            return Err(io::Error::new(
                ErrorKind::UnexpectedEof,
                "BHTTP payload incomplete",
            ));
        }
        pending.extend_from_slice(&chunk[..read]);
    }
    let payload = pending.drain(..payload_len).collect();
    Ok(Frame {
        mode,
        sid,
        seq,
        length_hint,
        payload,
    })
}

async fn handle_probe(stream: &mut TcpStream, frame: &Frame) -> io::Result<()> {
    if !valid_probe(frame) {
        return send_status(stream, STATUS_ERROR, b"invalid BHTTP v1 probe").await;
    }
    let clear = crypt(&frame.payload, &frame.sid, MODE_PROBE, frame.seq, false);
    let submode = clear[5];
    let parameter = u32::from_be_bytes(clear[6..10].try_into().unwrap()) as usize;
    let response_size = if submode == MODE_DOWNLOAD {
        parameter.max(10)
    } else {
        10
    };
    if response_size > 524_288 {
        return send_status(stream, STATUS_ERROR, b"BHTTP v1 probe too large").await;
    }
    let mut response = vec![0u8; response_size];
    response[..4].copy_from_slice(b"BHP1");
    response[4] = 1;
    response[5] = submode;
    response[6..10].copy_from_slice(&(parameter as u32).to_be_bytes());
    for (index, byte) in response.iter_mut().enumerate().skip(10) {
        *byte = (index.wrapping_mul(31) & 0xff) as u8;
    }
    let encrypted = crypt(&response, &frame.sid, MODE_PROBE, frame.seq, true);
    let response_count = if submode == MODE_ACK {
        parameter.clamp(1, 256)
    } else {
        1
    };
    for _ in 0..response_count {
        send_status(stream, STATUS_OK, &encrypted).await?;
    }
    Ok(())
}

async fn send_status(stream: &mut TcpStream, status: u8, data: &[u8]) -> io::Result<()> {
    let mut response = Vec::with_capacity(5 + data.len());
    response.push(status);
    response.extend_from_slice(&(data.len() as u32).to_be_bytes());
    response.extend_from_slice(data);
    stream.write_all(&response).await
}

async fn send_download(
    stream: &mut TcpStream,
    sid: &[u8; 16],
    seq: u64,
    mode: u8,
    data: &[u8],
) -> io::Result<()> {
    let encrypted = crypt(data, sid, mode, seq, true);
    let payload_len = 4 + encrypted.len();
    let mut response = Vec::with_capacity(5 + payload_len);
    response.push(STATUS_DATA);
    response.extend_from_slice(&(payload_len as u32).to_be_bytes());
    response.extend_from_slice(&(data.len() as u32).to_be_bytes());
    response.extend_from_slice(&encrypted);
    stream.write_all(&response).await
}

fn crypt(data: &[u8], sid: &[u8; 16], mode: u8, seq: u64, isr: bool) -> Vec<u8> {
    if data.is_empty() {
        return Vec::new();
    }
    let mut seed = Vec::with_capacity(26);
    seed.extend_from_slice(sid);
    seed.push(mode);
    seed.extend_from_slice(&seq.to_be_bytes());
    seed.push(u8::from(isr));
    let mut output = vec![0u8; data.len()];
    for (block_index, (input, out)) in data.chunks(32).zip(output.chunks_mut(32)).enumerate() {
        let mut hasher = Sha256::new();
        hasher.update(&seed);
        hasher.update((block_index as u32).to_be_bytes());
        let key_stream = hasher.finalize();
        for ((source, target), key) in input.iter().zip(out.iter_mut()).zip(key_stream.iter()) {
            *target = *source ^ *key;
        }
    }
    output
}

fn unix_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

#[cfg(test)]
mod tests {
    use super::{
        crypt, detect_candidate, detect_confident, detect_marked_http_upgrade, handle_connection,
        BhttpRoute, BhttpServer, Session, MAX_DOWNLOAD_BUFFER, MODE_ACK, MODE_BATCH, MODE_DOWNLOAD,
        MODE_PROBE, MODE_UPLOAD, STATUS_DATA, STATUS_OK,
    };
    use std::io;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::{TcpListener, TcpStream};
    use tokio::time::{timeout, Duration};

    fn frame(
        mode: u8,
        sid: &[u8; 16],
        seq: u64,
        payload: &[u8],
        length_hint: Option<u32>,
    ) -> Vec<u8> {
        let mut bytes = Vec::with_capacity(29 + payload.len());
        bytes.push(mode);
        bytes.extend_from_slice(sid);
        bytes.extend_from_slice(&seq.to_be_bytes());
        bytes.extend_from_slice(&length_hint.unwrap_or(payload.len() as u32).to_be_bytes());
        bytes.extend_from_slice(payload);
        bytes
    }

    async fn read_status(stream: &mut TcpStream) -> io::Result<(u8, Vec<u8>)> {
        let mut header = [0u8; 5];
        stream.read_exact(&mut header).await?;
        let len = u32::from_be_bytes(header[1..5].try_into().unwrap()) as usize;
        let mut payload = vec![0u8; len];
        stream.read_exact(&mut payload).await?;
        Ok((header[0], payload))
    }

    #[tokio::test]
    async fn download_buffer_applies_backpressure_and_resumes_after_poll() {
        let session = std::sync::Arc::new(Session::new([0x31; 16]));
        let payload = vec![0x5a; MAX_DOWNLOAD_BUFFER + 64 * 1024];
        let producer_session = session.clone();
        let producer = tokio::spawn(async move {
            producer_session.push_download_data(&payload).await;
        });

        timeout(Duration::from_secs(2), async {
            loop {
                if session.download_buffer.lock().await.bytes.len() == MAX_DOWNLOAD_BUFFER {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(1)).await;
            }
        })
        .await
        .expect("producer should fill the bounded buffer");
        assert_eq!(
            session.download_buffer.lock().await.bytes.len(),
            MAX_DOWNLOAD_BUFFER
        );

        let first = session.take_download(0, MAX_DOWNLOAD_BUFFER).await;
        assert_eq!(first.len(), MAX_DOWNLOAD_BUFFER);
        timeout(Duration::from_secs(2), producer)
            .await
            .expect("producer should resume after the poll frees space")
            .unwrap();
        assert_eq!(session.download_buffer.lock().await.bytes.len(), 64 * 1024);
    }

    #[tokio::test]
    async fn upload_frames_arriving_out_of_order_are_written_in_sequence() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let target_addr = listener.local_addr().unwrap().to_string();
        let target = tokio::spawn(async move {
            let (mut stream, _) = listener.accept().await.unwrap();
            let mut received = [0u8; 16];
            stream.read_exact(&mut received).await.unwrap();
            assert_eq!(&received, b"firstsecondthird");
        });

        let session = std::sync::Arc::new(Session::new([0x32; 16]));
        session
            .write_upload(2, b"third".to_vec(), &target_addr)
            .await
            .unwrap();
        assert_eq!(session.upload.lock().await.pending_bytes, 5);
        session
            .write_upload(1, b"second".to_vec(), &target_addr)
            .await
            .unwrap();
        assert_eq!(session.upload.lock().await.pending_bytes, 11);
        session
            .write_upload(0, b"first".to_vec(), &target_addr)
            .await
            .unwrap();
        assert_eq!(session.upload.lock().await.pending_bytes, 0);
        target.await.unwrap();

        let error = session
            .write_upload(100, vec![0], &target_addr)
            .await
            .unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::InvalidData);
    }

    #[tokio::test]
    async fn expected_upload_frame_can_drain_a_full_reorder_buffer() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let target_addr = listener.local_addr().unwrap().to_string();
        let target = tokio::spawn(async move {
            let (mut stream, _) = listener.accept().await.unwrap();
            let mut received = vec![0u8; 9 * super::MAX_FRAME_PAYLOAD];
            stream.read_exact(&mut received).await.unwrap();
            for (seq, chunk) in received.chunks_exact(super::MAX_FRAME_PAYLOAD).enumerate() {
                assert!(chunk.iter().all(|byte| *byte == seq as u8));
            }
        });

        let session = std::sync::Arc::new(Session::new([0x36; 16]));
        session
            .write_upload(2, vec![2; super::MAX_FRAME_PAYLOAD], &target_addr)
            .await
            .unwrap();
        session
            .write_upload(1, vec![1; super::MAX_FRAME_PAYLOAD], &target_addr)
            .await
            .unwrap();
        for seq in 3..=8 {
            session
                .write_upload(seq, vec![seq as u8; super::MAX_FRAME_PAYLOAD], &target_addr)
                .await
                .unwrap();
        }
        assert_eq!(
            session.upload.lock().await.pending_bytes,
            super::MAX_UPLOAD_PENDING_BYTES
        );
        session
            .write_upload(0, vec![0; super::MAX_FRAME_PAYLOAD], &target_addr)
            .await
            .unwrap();
        assert_eq!(session.upload.lock().await.pending_bytes, 0);
        target.await.unwrap();
    }

    #[tokio::test]
    async fn target_connection_can_retry_after_a_transient_refusal() {
        let reserved = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let target_addr = reserved.local_addr().unwrap().to_string();
        drop(reserved);

        let session = std::sync::Arc::new(Session::new([0x34; 16]));
        assert!(session.ensure_target(&target_addr).await.is_err());
        assert!(!session.target.lock().await.started);

        let listener = TcpListener::bind(&target_addr).await.unwrap();
        let target = tokio::spawn(async move {
            let (mut stream, _) = listener.accept().await.unwrap();
            let mut payload = [0u8; 5];
            stream.read_exact(&mut payload).await.unwrap();
            assert_eq!(&payload, b"retry");
        });
        let writer = session.ensure_target(&target_addr).await.unwrap();
        writer.lock().await.write_all(b"retry").await.unwrap();
        target.await.unwrap();
    }

    #[tokio::test]
    async fn active_bhttp_session_is_tracked_until_connection_guard_drops() {
        let server = BhttpServer::new("127.0.0.1:22");
        let sid = [0x35; 16];
        let guard = server.acquire_session(sid).await;
        let session = server.get_or_create_session(sid).await;
        assert_eq!(
            session
                .active_connections
                .load(std::sync::atomic::Ordering::Acquire),
            1
        );
        drop(guard);
        assert_eq!(
            session
                .active_connections
                .load(std::sync::atomic::Ordering::Acquire),
            0
        );
    }

    #[tokio::test]
    async fn empty_download_polls_do_not_retain_slots_or_reorder_after_eof() {
        let session = Session::new([0x33; 16]);
        session.push_download_data(b"banner").await;
        session.mark_target_eof().await;

        assert!(session.take_download_slot(2, 1024).await.is_empty());
        assert_eq!(session.download_slots.lock().await.next_seq, 0);
        assert_eq!(session.take_download_slot(0, 1024).await, b"banner");
        assert!(session.take_download_slot(1, 1024).await.is_empty());

        for seq in 2..2_002 {
            assert!(session.take_download_slot(seq, 1024).await.is_empty());
        }
        let slots = session.download_slots.lock().await;
        assert_eq!(slots.next_seq, 2_002);
        assert_eq!(slots.frames.len(), 1);
        drop(slots);

        session.acknowledge_download(2_002).await;
        assert_eq!(session.download_slots.lock().await.frames.len(), 1);
        session.acknowledge_download(2_001).await;
        assert!(session.download_slots.lock().await.frames.is_empty());
    }

    #[test]
    fn cipher_matches_expected_shape_and_is_deterministic() {
        let sid = [0x42; 16];
        let data = b"BHTTP bytes, not plaintext on the wire";
        let encrypted = crypt(data, &sid, MODE_UPLOAD, 7, false);
        assert_ne!(encrypted, data);
        assert_eq!(crypt(&encrypted, &sid, MODE_UPLOAD, 7, false), data);
        assert_ne!(encrypted, crypt(data, &sid, MODE_UPLOAD, 7, true));
    }

    #[tokio::test]
    async fn registration_and_known_session_are_detected_without_consuming_bytes() {
        let server = BhttpServer::new("127.0.0.1:22");
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let sid = [1u8; 16]; // First two bytes overlap HCR opcode/version.
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream
                .write_all(&frame(MODE_UPLOAD, &sid, 0, &[], Some(0)))
                .await
                .unwrap();
            tokio::time::sleep(Duration::from_millis(100)).await;
            stream
        });
        let (server_stream, _) = listener.accept().await.unwrap();
        assert_eq!(
            detect_confident(&server_stream, &server).await.unwrap(),
            BhttpRoute::Raw
        );
        assert_eq!(
            detect_candidate(&server_stream).await.unwrap(),
            BhttpRoute::Raw
        );
        let mut peeked = [0u8; 29];
        assert_eq!(server_stream.peek(&mut peeked).await.unwrap(), 29);
        assert_eq!(peeked[0], MODE_UPLOAD);
        drop(server_stream);
        drop(client.await.unwrap());

        let session = server.get_or_create_session(sid).await;
        assert_eq!(session.sid, sid);
        assert!(server.has_session(&sid).await);
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream
                .write_all(&frame(MODE_DOWNLOAD, &sid, 1, &[], Some(65_536)))
                .await
                .unwrap();
            stream
        });
        let (server_stream, _) = listener.accept().await.unwrap();
        assert_eq!(
            detect_confident(&server_stream, &server).await.unwrap(),
            BhttpRoute::Raw
        );
        drop(server_stream);
        drop(client.await.unwrap());
    }

    #[tokio::test]
    async fn probe_mode_is_recognized_only_after_valid_bhp1_payload() {
        let server = BhttpServer::new("127.0.0.1:22");
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let sid = [0x91; 16];
        let mut probe = b"BHP1".to_vec();
        probe.extend_from_slice(&[1, MODE_DOWNLOAD]);
        probe.extend_from_slice(&32u32.to_be_bytes());
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            let encrypted = crypt(&probe, &sid, MODE_PROBE, 0, false);
            stream
                .write_all(&frame(MODE_PROBE, &sid, 0, &encrypted, None))
                .await
                .unwrap();
            stream
        });
        let (server_stream, _) = listener.accept().await.unwrap();
        assert_eq!(
            detect_confident(&server_stream, &server).await.unwrap(),
            BhttpRoute::Raw
        );
        drop(server_stream);
        drop(client.await.unwrap());
    }

    #[tokio::test]
    async fn only_marked_http_upgrade_is_classified_as_bhttp() {
        for (request, expected) in [
            (
                b"GET /bhttp HTTP/1.1\r\nHost: vps\r\nUpgrade: websocket\r\n\r\n".as_slice(),
                true,
            ),
            (
                b"GET /ws HTTP/1.1\r\nHost: vps\r\nUpgrade: websocket\r\n\r\n".as_slice(),
                false,
            ),
        ] {
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address = listener.local_addr().unwrap();
            let request = request.to_vec();
            let client = tokio::spawn(async move {
                let mut stream = TcpStream::connect(address).await.unwrap();
                stream.write_all(&request).await.unwrap();
                stream
            });
            let (server_stream, _) = listener.accept().await.unwrap();
            assert_eq!(
                matches!(
                    detect_marked_http_upgrade(&server_stream).await.unwrap(),
                    BhttpRoute::HttpUpgrade { .. }
                ),
                expected
            );
            drop(server_stream);
            drop(client.await.unwrap());
        }
    }

    #[tokio::test]
    async fn bhttp_upload_and_download_relay_to_local_ssh_target() {
        let ssh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let target_addr = ssh_listener.local_addr().unwrap().to_string();
        let target = tokio::spawn(async move {
            let (mut stream, _) = ssh_listener.accept().await.unwrap();
            let mut bytes = [0u8; 5];
            stream.read_exact(&mut bytes).await.unwrap();
            stream.write_all(&bytes).await.unwrap();
        });

        let bhttp_server = BhttpServer::new(target_addr);
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let server = bhttp_server.clone();
        let server_task = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            handle_connection(stream, &server, None).await.unwrap();
        });

        let sid = [0x55; 16];
        let mut client = TcpStream::connect(address).await.unwrap();
        client
            .write_all(&frame(MODE_UPLOAD, &sid, 0, &[], Some(0)))
            .await
            .unwrap();
        assert_eq!(read_status(&mut client).await.unwrap(), (STATUS_OK, vec![]));

        let clear_upload = b"hello";
        let encrypted_upload = crypt(clear_upload, &sid, MODE_UPLOAD, 0, false);
        client
            .write_all(&frame(MODE_UPLOAD, &sid, 0, &encrypted_upload, None))
            .await
            .unwrap();
        assert_eq!(read_status(&mut client).await.unwrap(), (STATUS_OK, vec![]));

        client
            .write_all(&frame(MODE_DOWNLOAD, &sid, 0, &[], Some(65_536)))
            .await
            .unwrap();
        let (status, response) = timeout(Duration::from_secs(2), read_status(&mut client))
            .await
            .unwrap()
            .unwrap();
        assert_eq!(status, STATUS_DATA);
        assert_eq!(u32::from_be_bytes(response[..4].try_into().unwrap()), 5);
        let downloaded = crypt(&response[4..], &sid, MODE_DOWNLOAD, 0, true);
        assert_eq!(downloaded, clear_upload);

        client
            .write_all(&frame(MODE_ACK, &sid, 0, &[], Some(0)))
            .await
            .unwrap();
        assert_eq!(read_status(&mut client).await.unwrap(), (STATUS_OK, vec![]));
        drop(client);
        target.await.unwrap();
        server_task.await.unwrap();
    }

    #[tokio::test]
    async fn upload_data_can_start_at_seq_one_after_registration() {
        let ssh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let target_addr = ssh_listener.local_addr().unwrap().to_string();
        let target = tokio::spawn(async move {
            let (mut stream, _) = ssh_listener.accept().await.unwrap();
            let mut bytes = [0u8; 5];
            stream.read_exact(&mut bytes).await.unwrap();
            assert_eq!(&bytes, b"hello");
        });

        let server = BhttpServer::new(target_addr);
        let session = server.get_or_create_session([0x73; 16]).await;
        session
            .write_upload(1, b"hello".to_vec(), &server.target_addr)
            .await
            .unwrap();
        target.await.unwrap();
    }

    #[tokio::test]
    async fn idle_download_poll_waits_for_data_after_banner() {
        let session = BhttpServer::new("127.0.0.1:22")
            .get_or_create_session([0x71; 16])
            .await;
        session.download_buffer.lock().await.banner_delivered = true;

        let mut waiting = {
            let session = session.clone();
            tokio::spawn(async move { session.take_download(1, 64).await })
        };
        assert!(
            timeout(Duration::from_millis(100), async { (&mut waiting).await })
                .await
                .is_err()
        );

        session.download_buffer.lock().await.bytes.extend(b"alive");
        session.data_ready.notify_waiters();
        assert_eq!(
            timeout(Duration::from_secs(1), waiting)
                .await
                .unwrap()
                .unwrap(),
            b"alive"
        );
    }

    #[tokio::test]
    async fn bhttp_batch_returns_the_requested_window_and_ack_releases_it() {
        let ssh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let target_addr = ssh_listener.local_addr().unwrap().to_string();
        let target = tokio::spawn(async move {
            let (mut stream, _) = ssh_listener.accept().await.unwrap();
            let mut bytes = [0u8; 5];
            stream.read_exact(&mut bytes).await.unwrap();
            stream.write_all(&bytes).await.unwrap();
        });

        let bhttp_server = BhttpServer::new(target_addr);
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let server = bhttp_server.clone();
        let server_task = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            handle_connection(stream, &server, None).await.unwrap();
        });

        let sid = [0x62; 16];
        let mut client = TcpStream::connect(address).await.unwrap();
        client
            .write_all(&frame(MODE_UPLOAD, &sid, 0, &[], Some(0)))
            .await
            .unwrap();
        assert_eq!(read_status(&mut client).await.unwrap(), (STATUS_OK, vec![]));
        let upload = crypt(b"hello", &sid, MODE_UPLOAD, 0, false);
        client
            .write_all(&frame(MODE_UPLOAD, &sid, 0, &upload, None))
            .await
            .unwrap();
        assert_eq!(read_status(&mut client).await.unwrap(), (STATUS_OK, vec![]));

        let mut batch = 5u32.to_be_bytes().to_vec();
        batch.extend_from_slice(&2u16.to_be_bytes());
        let encrypted = crypt(&batch, &sid, MODE_BATCH, 0, false);
        client
            .write_all(&frame(MODE_BATCH, &sid, 0, &encrypted, None))
            .await
            .unwrap();
        let (status, first) = read_status(&mut client).await.unwrap();
        assert_eq!(status, STATUS_DATA);
        assert_eq!(u32::from_be_bytes(first[..4].try_into().unwrap()), 5);
        assert_eq!(crypt(&first[4..], &sid, MODE_BATCH, 0, true), b"hello");
        let (status, second) = read_status(&mut client).await.unwrap();
        assert_eq!(status, STATUS_DATA);
        assert_eq!(second, 0u32.to_be_bytes());

        client
            .write_all(&frame(MODE_ACK, &sid, 1, &[], Some(0)))
            .await
            .unwrap();
        assert_eq!(read_status(&mut client).await.unwrap(), (STATUS_OK, vec![]));
        drop(client);
        target.await.unwrap();
        server_task.await.unwrap();
    }
}
