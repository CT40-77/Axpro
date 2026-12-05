use std::collections::HashMap;
use std::sync::Arc;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{mpsc, Mutex, RwLock};
use tokio::time::{timeout, Duration};

const XHTTP_SESSION_READ_TIMEOUT: Duration = Duration::from_secs(24 * 60 * 60);
const XHTTP_UPLOAD_READ_TIMEOUT: Duration = Duration::from_secs(120);

use tokio_rustls::rustls::{self, Certificate, PrivateKey};
use tokio_rustls::TlsAcceptor;

/// Tipo de erro unificado para o projeto
pub(crate) type XhttpError = Box<dyn std::error::Error + Send + Sync>;

/// Sessão xHTTP ativa com canais para comunicação GET<->POST<->SSH
#[allow(dead_code)]
struct XhttpSession {
    post_tx: mpsc::Sender<Vec<u8>>,
    active: Arc<RwLock<bool>>,
}

static SESSIONS: once_cell::sync::Lazy<Arc<Mutex<HashMap<String, XhttpSession>>>> =
    once_cell::sync::Lazy::new(|| Arc::new(Mutex::new(HashMap::new())));

#[tokio::main]
async fn main() -> Result<(), XhttpError> {
    let port = get_port();
    let status = get_status();
    let ssh_port = get_ssh_port();

    println!("[Mpro] xHTTP v3.3.4 (XHTTP + SSL Payload Support)");
    println!(
        "[xHTTP] Porta: {} | SSH Backend: 127.0.0.1:{}",
        port, ssh_port
    );

    let listener = TcpListener::bind(format!("[::]:{}", port))
        .await
        .map_err(|e| Box::new(e) as XhttpError)?;
    let status_arc = Arc::new(status);

    loop {
        match listener.accept().await {
            Ok((client_stream, addr)) => {
                crate::relay::tune_tcp_stream(&client_stream);
                let status = status_arc.clone();
                tokio::spawn(async move {
                    if let Err(e) = handle_xhttp_client(client_stream, &status, ssh_port).await {
                        println!("[xHTTP] Erro cliente {}: {}", addr, e);
                    }
                });
            }
            Err(e) => {
                println!("[xHTTP] Erro aceitar conexao: {}", e);
            }
        }
    }
}

pub(crate) async fn handle_xhttp_client(
    stream: TcpStream,
    status: &str,
    ssh_port: u16,
) -> Result<(), XhttpError> {
    crate::relay::tune_tcp_stream(&stream);
    let mut peek_buf = [0u8; 3];
    let peek_result = timeout(Duration::from_secs(10), stream.peek(&mut peek_buf)).await;
    let bytes_peeked = match peek_result {
        Ok(Ok(n)) => n,
        _ => return Ok(()),
    };

    if bytes_peeked == 0 {
        return Ok(());
    }
    let first_byte = peek_buf[0];

    if first_byte == 0x16 {
        return handle_tls_dual(stream, status, ssh_port).await;
    }

    if first_byte >= 0x41 && first_byte <= 0x5A {
        return handle_http_dual_raw(stream, status, ssh_port).await;
    }

    handle_ssh_direct(stream, ssh_port).await
}

async fn handle_tls_dual(stream: TcpStream, status: &str, ssh_port: u16) -> Result<(), XhttpError> {
    crate::relay::tune_tcp_stream(&stream);
    let cert_path = "/opt/mpro/cert.pem";
    let key_path = "/opt/mpro/key.pem";

    let config = build_tls_config(cert_path, key_path)?;
    let acceptor = TlsAcceptor::from(Arc::new(config));
    let mut tls_stream = acceptor
        .accept(stream)
        .await
        .map_err(|e| Box::new(e) as XhttpError)?;

    let data = read_http_initial(&mut tls_stream, Duration::from_secs(3)).await?;
    if data.is_empty() {
        return Ok(());
    }
    let http_str = String::from_utf8_lossy(&data);

    if http_str.contains("x-session-id")
        || http_str.contains("/ssh/")
        || http_str.contains("/xhttp/")
    {
        if let Some((method, path)) = parse_http_request(&http_str) {
            match method.as_str() {
                "GET" => {
                    return handle_xhttp_get_tls(&mut tls_stream, &path, status, ssh_port).await
                }
                "POST" => {
                    return handle_xhttp_post_tls(&mut tls_stream, &data, &path, status).await
                }
                _ => {}
            }
        }
    }

    if http_str.contains("HTTP/1.") {
        let resp = format!(
            "HTTP/1.1 101 ({})\r\n\r\nHTTP/1.1 200 ({})\r\n\r\n",
            status, status
        );
        tls_stream
            .write_all(resp.as_bytes())
            .await
            .map_err(|e| Box::new(e) as XhttpError)?;
        return handle_ssh_direct_tls(tls_stream, ssh_port, None).await;
    }

    handle_ssh_direct_tls(tls_stream, ssh_port, Some(data)).await
}

async fn handle_http_dual_raw(
    mut stream: TcpStream,
    status: &str,
    ssh_port: u16,
) -> Result<(), XhttpError> {
    let data = read_http_initial(&mut stream, Duration::from_secs(3)).await?;
    if data.is_empty() {
        return Ok(());
    }
    let http_str = String::from_utf8_lossy(&data);
    let is_http_tunnel = http_str.contains("HTTP/1.");

    if http_str.contains("x-session-id")
        || http_str.contains("/ssh/")
        || http_str.contains("/xhttp/")
    {
        if let Some((method, path)) = parse_http_request(&http_str) {
            match method.as_str() {
                "GET" => return handle_xhttp_get_raw(&mut stream, &path, status, ssh_port).await,
                "POST" => return handle_xhttp_post_raw(&mut stream, &data, &path, status).await,
                _ => {}
            }
        }
    }

    if is_http_tunnel {
        let resp = format!(
            "HTTP/1.1 101 ({})\r\n\r\nHTTP/1.1 200 ({})\r\n\r\n",
            status, status
        );
        stream
            .write_all(resp.as_bytes())
            .await
            .map_err(|e| Box::new(e) as XhttpError)?;
    }

    let mut ssh = timeout(
        Duration::from_secs(5),
        TcpStream::connect(format!("127.0.0.1:{}", ssh_port)),
    )
    .await
    .map_err(|_| {
        Box::new(std::io::Error::new(
            std::io::ErrorKind::TimedOut,
            "SSH Connect Timeout",
        )) as XhttpError
    })?
    .map_err(|e| Box::new(e) as XhttpError)?;
    crate::relay::tune_tcp_stream(&ssh);
    if !is_http_tunnel {
        ssh.write_all(&data)
            .await
            .map_err(|e| Box::new(e) as XhttpError)?;
    }
    let _ = crate::relay::copy_bidirectional(&mut stream, &mut ssh).await;
    Ok(())
}

async fn handle_ssh_direct(mut stream: TcpStream, ssh_port: u16) -> Result<(), XhttpError> {
    let mut ssh = timeout(
        Duration::from_secs(5),
        TcpStream::connect(format!("127.0.0.1:{}", ssh_port)),
    )
    .await
    .map_err(|_| {
        Box::new(std::io::Error::new(
            std::io::ErrorKind::TimedOut,
            "SSH Connect Timeout",
        )) as XhttpError
    })?
    .map_err(|e| Box::new(e) as XhttpError)?;
    crate::relay::tune_tcp_stream(&ssh);
    let _ = crate::relay::copy_bidirectional(&mut stream, &mut ssh).await;
    Ok(())
}

async fn handle_ssh_direct_tls(
    mut tls_stream: tokio_rustls::server::TlsStream<TcpStream>,
    ssh_port: u16,
    initial_data: Option<Vec<u8>>,
) -> Result<(), XhttpError> {
    let mut ssh = timeout(
        Duration::from_secs(5),
        TcpStream::connect(format!("127.0.0.1:{}", ssh_port)),
    )
    .await
    .map_err(|_| {
        Box::new(std::io::Error::new(
            std::io::ErrorKind::TimedOut,
            "SSH Connect Timeout",
        )) as XhttpError
    })?
    .map_err(|e| Box::new(e) as XhttpError)?;
    crate::relay::tune_tcp_stream(&ssh);
    if let Some(data) = initial_data {
        ssh.write_all(&data)
            .await
            .map_err(|e| Box::new(e) as XhttpError)?;
    }
    let _ = crate::relay::copy_bidirectional(&mut tls_stream, &mut ssh).await;
    Ok(())
}

const MAX_XHTTP_HEADER: usize = 16 * 1024;

/// Lê o primeiro bloco HTTP completo sem descartar bytes do corpo coalescidos.
async fn read_http_initial<R>(reader: &mut R, wait: Duration) -> Result<Vec<u8>, XhttpError>
where
    R: AsyncRead + Unpin,
{
    let mut data = vec![0u8; 4096];
    let length = timeout(wait, reader.read(&mut data))
        .await
        .map_err(|_| {
            Box::new(std::io::Error::new(
                std::io::ErrorKind::TimedOut,
                "XHTTP initial read timeout",
            )) as XhttpError
        })?
        .map_err(|error| Box::new(error) as XhttpError)?;
    data.truncate(length);
    if length == 0 || !is_http_request_candidate(&data) || find_http_header_end(&data).is_some() {
        return Ok(data);
    }

    while data.len() < MAX_XHTTP_HEADER {
        let mut chunk = vec![0u8; (MAX_XHTTP_HEADER - data.len()).min(4096)];
        let length = timeout(Duration::from_secs(3), reader.read(&mut chunk))
            .await
            .map_err(|_| {
                Box::new(std::io::Error::new(
                    std::io::ErrorKind::TimedOut,
                    "XHTTP header read timeout",
                )) as XhttpError
            })?
            .map_err(|error| Box::new(error) as XhttpError)?;
        if length == 0 {
            break;
        }
        data.extend_from_slice(&chunk[..length]);
        if find_http_header_end(&data).is_some() {
            break;
        }
    }
    Ok(data)
}

fn is_http_request_candidate(data: &[u8]) -> bool {
    const METHODS: &[&[u8]] = &[
        b"GET", b"POST", b"HEAD", b"PUT", b"DELETE", b"OPTIONS", b"PATCH", b"CONNECT",
    ];
    let line_end = data
        .iter()
        .position(|byte| *byte == b'\n')
        .unwrap_or(data.len());
    let line = &data[..line_end];
    let method_end = line
        .iter()
        .position(|byte| byte.is_ascii_whitespace())
        .unwrap_or(line.len());
    let method = &line[..method_end];
    METHODS
        .iter()
        .any(|candidate| candidate.starts_with(method))
        && (method_end == line.len() || line[method_end].is_ascii_whitespace())
}

fn find_http_header_end(data: &[u8]) -> Option<usize> {
    data.windows(4)
        .position(|window| window == b"\r\n\r\n")
        .map(|position| position + 4)
        .or_else(|| {
            data.windows(2)
                .position(|window| window == b"\n\n")
                .map(|position| position + 2)
        })
}

async fn handle_xhttp_get_tls(
    tls: &mut tokio_rustls::server::TlsStream<TcpStream>,
    path: &str,
    status: &str,
    ssh_port: u16,
) -> Result<(), XhttpError> {
    let (sid, _) = extract_path_info(path);
    let ssh = timeout(
        Duration::from_secs(5),
        TcpStream::connect(format!("127.0.0.1:{}", ssh_port)),
    )
    .await
    .map_err(|_| {
        Box::new(std::io::Error::new(
            std::io::ErrorKind::TimedOut,
            "SSH Connect Timeout",
        )) as XhttpError
    })?
    .map_err(|e| Box::new(e) as XhttpError)?;
    let (mut sr, mut sw) = ssh.into_split();
    let (ptx, mut prx) = mpsc::channel::<Vec<u8>>(1024);
    let (gtx, mut grx) = mpsc::channel::<Vec<u8>>(1024);
    let act = Arc::new(RwLock::new(true));
    SESSIONS.lock().await.insert(
        sid.clone(),
        XhttpSession {
            post_tx: ptx,
            active: act.clone(),
        },
    );
    let act_c = act.clone();
    tokio::spawn(async move {
        while let Some(d) = prx.recv().await {
            if !*act_c.read().await {
                break;
            }
            let _ = sw.write_all(&d).await;
        }
    });
    let gtx_c = gtx.clone();
    tokio::spawn(async move {
        let mut b = vec![0u8; 64 * 1024];
        while let Ok(Ok(n)) = timeout(XHTTP_SESSION_READ_TIMEOUT, sr.read(&mut b)).await {
            if n == 0 || gtx_c.send(b[..n].to_vec()).await.is_err() {
                break;
            }
        }
    });
    drop(gtx);
    let resp = format!(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nX-Session-ID: {}\r\nX-Status: {}\r\n\r\n",
        sid, status
    );
    tls.write_all(resp.as_bytes())
        .await
        .map_err(|e| Box::new(e) as XhttpError)?;
    while let Some(d) = grx.recv().await {
        if tls
            .write_all(format!("{:x}\r\n", d.len()).as_bytes())
            .await
            .is_err()
        {
            break;
        }
        if tls.write_all(&d).await.is_err() {
            break;
        }
        if tls.write_all(b"\r\n").await.is_err() {
            break;
        }
    }
    let _ = tls.write_all(b"0\r\n\r\n").await;
    *act.write().await = false;
    SESSIONS.lock().await.remove(&sid);
    Ok(())
}

async fn handle_xhttp_get_raw(
    stream: &mut TcpStream,
    path: &str,
    status: &str,
    ssh_port: u16,
) -> Result<(), XhttpError> {
    let (sid, _) = extract_path_info(path);
    let ssh = timeout(
        Duration::from_secs(5),
        TcpStream::connect(format!("127.0.0.1:{}", ssh_port)),
    )
    .await
    .map_err(|_| {
        Box::new(std::io::Error::new(
            std::io::ErrorKind::TimedOut,
            "SSH Connect Timeout",
        )) as XhttpError
    })?
    .map_err(|e| Box::new(e) as XhttpError)?;
    let (mut sr, mut sw) = ssh.into_split();
    let (ptx, mut prx) = mpsc::channel::<Vec<u8>>(1024);
    let (gtx, mut grx) = mpsc::channel::<Vec<u8>>(1024);
    SESSIONS.lock().await.insert(
        sid.clone(),
        XhttpSession {
            post_tx: ptx,
            active: Arc::new(RwLock::new(true)),
        },
    );
    tokio::spawn(async move {
        while let Some(d) = prx.recv().await {
            let _ = sw.write_all(&d).await;
        }
    });
    let gtx_c = gtx.clone();
    tokio::spawn(async move {
        let mut b = vec![0u8; 64 * 1024];
        while let Ok(Ok(n)) = timeout(XHTTP_SESSION_READ_TIMEOUT, sr.read(&mut b)).await {
            if n == 0 || gtx_c.send(b[..n].to_vec()).await.is_err() {
                break;
            }
        }
    });
    drop(gtx);
    let resp = format!(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nX-Session-ID: {}\r\nX-Status: {}\r\n\r\n",
        sid, status
    );
    stream
        .write_all(resp.as_bytes())
        .await
        .map_err(|e| Box::new(e) as XhttpError)?;
    while let Some(d) = grx.recv().await {
        if stream
            .write_all(format!("{:x}\r\n", d.len()).as_bytes())
            .await
            .is_err()
        {
            break;
        }
        if stream.write_all(&d).await.is_err() {
            break;
        }
        if stream.write_all(b"\r\n").await.is_err() {
            break;
        }
    }
    let _ = stream.write_all(b"0\r\n\r\n").await;
    SESSIONS.lock().await.remove(&sid);
    Ok(())
}

async fn handle_xhttp_post_tls(
    tls: &mut tokio_rustls::server::TlsStream<TcpStream>,
    req: &[u8],
    path: &str,
    _: &str,
) -> Result<(), XhttpError> {
    let (sid, _) = extract_path_info(path);
    let cl = extract_content_length_from_bytes(req).unwrap_or(0);
    let h_end = req.windows(4).position(|w| w == b"\r\n\r\n").unwrap_or(0) + 4;
    let mut body = req[h_end..].to_vec();
    while body.len() < cl {
        let mut b = vec![0u8; cl - body.len()];
        let n = timeout(XHTTP_UPLOAD_READ_TIMEOUT, tls.read(&mut b))
            .await
            .map_err(|_| {
                Box::new(std::io::Error::new(
                    std::io::ErrorKind::TimedOut,
                    "POST Read Timeout",
                )) as XhttpError
            })?
            .map_err(|e| Box::new(e) as XhttpError)?;
        if n == 0 {
            break;
        }
        body.extend_from_slice(&b[..n]);
    }
    if let Some(s) = SESSIONS.lock().await.get(&sid) {
        let _ = s.post_tx.send(body).await;
    }
    tls.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        .await
        .map_err(|e| Box::new(e) as XhttpError)?;
    Ok(())
}

async fn handle_xhttp_post_raw(
    stream: &mut TcpStream,
    req: &[u8],
    path: &str,
    _: &str,
) -> Result<(), XhttpError> {
    let (sid, _) = extract_path_info(path);
    let cl = extract_content_length_from_bytes(req).unwrap_or(0);
    let h_end = req.windows(4).position(|w| w == b"\r\n\r\n").unwrap_or(0) + 4;
    let mut body = req[h_end..].to_vec();
    while body.len() < cl {
        let mut b = vec![0u8; cl - body.len()];
        let n = timeout(XHTTP_UPLOAD_READ_TIMEOUT, stream.read(&mut b))
            .await
            .map_err(|_| {
                Box::new(std::io::Error::new(
                    std::io::ErrorKind::TimedOut,
                    "POST Read Timeout",
                )) as XhttpError
            })?
            .map_err(|e| Box::new(e) as XhttpError)?;
        if n == 0 {
            break;
        }
        body.extend_from_slice(&b[..n]);
    }
    if let Some(s) = SESSIONS.lock().await.get(&sid) {
        let _ = s.post_tx.send(body).await;
    }
    stream
        .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        .await
        .map_err(|e| Box::new(e) as XhttpError)?;
    Ok(())
}

fn parse_http_request(data: &str) -> Option<(String, String)> {
    let line = data.lines().next()?;
    let p: Vec<&str> = line.split_whitespace().collect();
    if p.len() >= 2 {
        Some((p[0].to_string(), p[1].to_string()))
    } else {
        None
    }
}

fn extract_path_info(path: &str) -> (String, Option<u64>) {
    let p = path
        .split('?')
        .next()
        .unwrap_or(path)
        .trim_start_matches('/')
        .split('/')
        .collect::<Vec<&str>>();
    if p.is_empty() || p[0].is_empty() {
        return (String::new(), None);
    }
    if p.len() >= 2 {
        if ["ssh", "xhttp", "split"].contains(&p[0]) {
            return (
                p[1].to_string(),
                if p.len() >= 3 {
                    p[2].parse().ok()
                } else {
                    None
                },
            );
        }
        return (p[0].to_string(), p[1].parse().ok());
    }
    (p[0].to_string(), None)
}

fn extract_content_length_from_bytes(data: &[u8]) -> Option<usize> {
    let s = String::from_utf8_lossy(data);
    for l in s.lines() {
        if l.to_lowercase().starts_with("content-length:") {
            return l.split(':').nth(1)?.trim().parse().ok();
        }
    }
    None
}

fn build_tls_config(cp: &str, kp: &str) -> Result<rustls::ServerConfig, XhttpError> {
    let certs: Vec<Certificate> = rustls_pemfile::certs(&mut std::io::BufReader::new(
        std::fs::File::open(cp).map_err(|e| Box::new(e) as XhttpError)?,
    ))
    .map_err(|e| Box::new(e) as XhttpError)?
    .into_iter()
    .map(Certificate)
    .collect();
    let keys: Vec<PrivateKey> = rustls_pemfile::pkcs8_private_keys(&mut std::io::BufReader::new(
        std::fs::File::open(kp).map_err(|e| Box::new(e) as XhttpError)?,
    ))
    .map_err(|e| Box::new(e) as XhttpError)?
    .into_iter()
    .map(PrivateKey)
    .collect();
    if certs.is_empty() || keys.is_empty() {
        return Err(Box::new(std::io::Error::new(
            std::io::ErrorKind::Other,
            "Certs empty",
        )) as XhttpError);
    }
    let mut c = rustls::ServerConfig::builder()
        .with_safe_defaults()
        .with_no_client_auth()
        .with_single_cert(certs, keys.into_iter().next().unwrap())
        .map_err(|e| Box::new(e) as XhttpError)?;
    c.alpn_protocols = vec![b"http/1.1".to_vec(), b"h2".to_vec()];
    Ok(c)
}

fn get_port() -> u16 {
    std::env::args()
        .enumerate()
        .find(|(_, a)| a == "--port" || a == "-p")
        .and_then(|(i, _)| std::env::args().nth(i + 1))
        .and_then(|a| a.parse().ok())
        .unwrap_or(443)
}
fn get_ssh_port() -> u16 {
    std::env::args()
        .enumerate()
        .find(|(_, a)| a == "--ssh-port")
        .and_then(|(i, _)| std::env::args().nth(i + 1))
        .and_then(|a| a.parse().ok())
        .unwrap_or(22)
}
fn get_status() -> String {
    std::env::args()
        .enumerate()
        .find(|(_, a)| a == "--status" || a == "-s")
        .and_then(|(i, _)| std::env::args().nth(i + 1))
        .unwrap_or("@Mpro".to_string())
}
fn generate_session_id() -> String {
    format!(
        "{:x}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_millis()
    )
}

#[cfg(test)]
mod tests {
    use super::{handle_xhttp_client, read_http_initial};
    use std::time::Duration;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::{TcpListener, TcpStream};
    use tokio::time::timeout;

    #[tokio::test]
    async fn fragmented_http_header_and_coalesced_body_are_preserved() {
        let (mut writer, mut reader) = tokio::io::duplex(1024);
        let write_task = tokio::spawn(async move {
            writer
                .write_all(b"GET /xhttp/session HTTP/1.1\r\nHost: ")
                .await
                .unwrap();
            tokio::time::sleep(Duration::from_millis(10)).await;
            writer.write_all(b"example\r\n\r\nbody").await.unwrap();
        });

        let request = read_http_initial(&mut reader, Duration::from_secs(1))
            .await
            .unwrap();
        write_task.await.unwrap();
        assert_eq!(
            request,
            b"GET /xhttp/session HTTP/1.1\r\nHost: example\r\n\r\nbody"
        );
    }

    #[tokio::test]
    async fn independent_xhttp_preserves_raw_ssh_banner() {
        let ssh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let ssh_port = ssh_listener.local_addr().unwrap().port();
        let ssh = tokio::spawn(async move {
            let (mut stream, _) = ssh_listener.accept().await.unwrap();
            let mut banner = vec![0; b"SSH-2.0-client\r\n".len()];
            stream.read_exact(&mut banner).await.unwrap();
            assert_eq!(banner, b"SSH-2.0-client\r\n");
            stream.write_all(b"SSH-2.0-server\r\n").await.unwrap();
        });

        let xhttp_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let xhttp_address = xhttp_listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (stream, _) = xhttp_listener.accept().await.unwrap();
            handle_xhttp_client(stream, "test-status", ssh_port)
                .await
                .unwrap();
        });

        let mut client = TcpStream::connect(xhttp_address).await.unwrap();
        client.write_all(b"SSH-2.0-client\r\n").await.unwrap();
        let mut banner = vec![0; b"SSH-2.0-server\r\n".len()];
        timeout(Duration::from_secs(2), client.read_exact(&mut banner))
            .await
            .expect("o banner do cliente deve chegar ao backend SSH")
            .unwrap();
        assert_eq!(banner, b"SSH-2.0-server\r\n");
        client.shutdown().await.unwrap();
        server.await.unwrap();
        ssh.await.unwrap();
    }

    #[tokio::test]
    async fn independent_xhttp_get_opens_ssh_session_and_streams_output() {
        let ssh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let ssh_port = ssh_listener.local_addr().unwrap().port();
        let ssh = tokio::spawn(async move {
            let (mut stream, _) = ssh_listener.accept().await.unwrap();
            stream.write_all(b"SSH-2.0-test\r\n").await.unwrap();
        });

        let xhttp_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let xhttp_address = xhttp_listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (stream, _) = xhttp_listener.accept().await.unwrap();
            handle_xhttp_client(stream, "test-status", ssh_port)
                .await
                .unwrap();
        });

        let mut client = TcpStream::connect(xhttp_address).await.unwrap();
        client
            .write_all(b"GET /xhttp/test-session HTTP/1.1\r\nHost: ")
            .await
            .unwrap();
        tokio::time::sleep(Duration::from_millis(10)).await;
        client.write_all(b"test\r\n\r\n").await.unwrap();

        let mut response = Vec::new();
        timeout(Duration::from_secs(2), client.read_to_end(&mut response))
            .await
            .expect("a resposta XHTTP deve finalizar quando o backend SSH fecha")
            .unwrap();
        let response = String::from_utf8_lossy(&response);
        assert!(response.starts_with("HTTP/1.1 200 OK\r\n"));
        assert!(response.contains("X-Session-ID: test-session\r\n"));
        assert!(response.contains("SSH-2.0-test\r\n"));
        server.await.unwrap();
        ssh.await.unwrap();
    }
}
