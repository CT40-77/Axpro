#[allow(dead_code)]
mod bhttp_server;
mod protocol;
mod relay;
mod security;
mod socks4;
mod socks5;
mod ssh;
mod tcp_fallback;
mod tls;
mod websocket;
#[allow(dead_code)]
mod xhttp;

use protocol::Protocol;
use std::env;
use std::io::{Error, ErrorKind};
#[cfg(target_os = "linux")]
use std::os::fd::AsRawFd;
use std::path::Path;
use std::sync::Arc;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream, UdpSocket};
use tokio::time::{timeout, Duration};

const BYPASS_DIR: &str = "/opt/mpro";

#[tokio::main]
async fn main() -> Result<(), Error> {
    let port = get_port();
    let status = get_status();
    let use_udp = has_arg("-u");
    let use_quic = has_arg("-q");
    let bypass_enabled = bypass_enabled_for_port(port);
    let multiprotocol_enabled = multiprotocol_enabled_for_port(port);
    let hcr_enabled = hcr_enabled_for_port(port);
    let bhttp_independent_enabled = bhttp_independent_enabled_for_port(port);
    let btun_independent_enabled = btun_independent_enabled_for_port(port);
    let xhttp_independent_enabled = xhttp_independent_enabled_for_port(port);
    let bhttp_enabled =
        (bhttp_enabled_for_port(port) && multiprotocol_enabled) || bhttp_independent_enabled;
    let ssh_only = has_arg("-ssh");
    let tls_enabled = has_arg("-t") || !has_arg("--no-tls");
    let quic_port = get_quic_port();

    println!("[Epro] Proxy TCP v2.6.0");
    println!("[TCP] Porta: {}", port);
    if hcr_enabled {
        println!("[HCR] Suporte por porta: ON ({})", port);
    }
    if bhttp_enabled {
        println!("[BHTTP] Suporte por porta: ON ({})", port);
    }
    if btun_independent_enabled {
        println!(
            "[BTUN] Encaminhamento independente por porta: ON ({})",
            port
        );
    }
    if xhttp_independent_enabled {
        println!("[XHTTP] Modo SSH independente por porta: ON ({})", port);
    }
    if multiprotocol_enabled {
        println!(
            "[MULTIPROTOCOLO] Detecção automática habilitada; status: {}",
            status
        );
    }
    if bypass_enabled {
        println!("[BYPASS] SSH_PROXY com payload HTTP ativo nesta porta");
    }

    if use_udp {
        println!("[UDP] Habilitado na porta: {}", port);
        let status_udp = status.clone();
        tokio::spawn(async move {
            if let Err(e) = start_udp(port, &status_udp).await {
                println!("[UDP] Erro: {}", e);
            }
        });
    }

    if use_quic {
        println!("[QUIC] Habilitado na porta: {}", quic_port);
        // QUIC permanece desativado: o binário não possui um listener QUIC real.
    }

    let bhttp_backend = bhttp_server::BhttpServer::new("127.0.0.1:22");
    if bhttp_enabled {
        tokio::spawn(bhttp_backend.clone().cleanup_loop());
    }
    let listener = TcpListener::bind(format!("[::]:{}", port)).await?;
    println!("Aguardando conexoes TCP...");
    start_http(
        listener,
        status,
        ssh_only,
        bypass_enabled,
        multiprotocol_enabled,
        hcr_enabled,
        tls_enabled,
        bhttp_enabled,
        bhttp_independent_enabled,
        btun_independent_enabled,
        xhttp_independent_enabled,
        bhttp_backend,
    )
    .await;
    Ok(())
}

async fn start_http(
    listener: TcpListener,
    status: String,
    ssh_only: bool,
    bypass_enabled: bool,
    multiprotocol_enabled: bool,
    hcr_enabled: bool,
    tls_enabled: bool,
    bhttp_enabled: bool,
    bhttp_independent_enabled: bool,
    btun_independent_enabled: bool,
    xhttp_independent_enabled: bool,
    bhttp_backend: bhttp_server::BhttpServer,
) {
    let status_arc = Arc::new(status);
    loop {
        match listener.accept().await {
            Ok((client_stream, addr)) => {
                // Não aplique BBR/TCP_NOTSENT_LOWAT antes de classificar o
                // protocolo: conexões HCR usam tuning conservador próprio.
                enable_quickack(&client_stream);
                let status = status_arc.clone();
                let bhttp_backend = bhttp_backend.clone();
                tokio::spawn(async move {
                    let result = handle_client_protocol(
                        client_stream,
                        &status,
                        ssh_only,
                        bypass_enabled,
                        multiprotocol_enabled,
                        hcr_enabled,
                        tls_enabled,
                        bhttp_enabled,
                        bhttp_independent_enabled,
                        btun_independent_enabled,
                        xhttp_independent_enabled,
                        &bhttp_backend,
                    )
                    .await;
                    if let Err(e) = result {
                        println!("Erro ao processar cliente {}: {}", addr, e);
                    }
                });
            }
            Err(e) => println!("Erro ao aceitar conexao: {}", e),
        }
    }
}

async fn handle_client_protocol(
    client_stream: TcpStream,
    status: &str,
    ssh_only: bool,
    bypass_enabled: bool,
    multiprotocol_enabled: bool,
    hcr_enabled: bool,
    tls_enabled: bool,
    bhttp_enabled: bool,
    bhttp_independent_enabled: bool,
    btun_independent_enabled: bool,
    xhttp_independent_enabled: bool,
    bhttp_backend: &bhttp_server::BhttpServer,
) -> Result<(), Error> {
    // A opção 1 é server-first, então mantém a sondagem HCR curta antes de seu
    // handshake. No multiprotocolo, o dispatcher espera o primeiro protocolo e
    // revalida HCR depois para não classificar um upgrade tardio como WebSocket.
    if hcr_enabled && !multiprotocol_enabled && !bhttp_independent_enabled {
        match protocol::detect_hcr(&client_stream).await? {
            protocol::HcrMatch::Raw => {
                println!("[HCR] Frame detectado; encaminhando ao servidor oficial");
                return tls::handle_hcr(client_stream)
                    .await
                    .map_err(|e| Error::new(ErrorKind::Other, format!("HCR: {e}")));
            }
            protocol::HcrMatch::HttpUpgrade {
                header_len,
                response,
            } => {
                println!("[HCR] Upgrade HTTP /hcr detectado; encaminhando ao servidor oficial");
                return handle_hcr_http_upgrade(client_stream, header_len, &response).await;
            }
            protocol::HcrMatch::None => {}
        }
    }

    // BTUN é um túnel IP (TUN), não um framing de bytes SSH. Encaminhe apenas
    // o handshake reconhecido ao serviço BTUN local; o SSH trafega dentro da VPN.
    if btun_independent_enabled && detect_btun_client_hello(&client_stream).await? {
        return relay_to_btun_backend(client_stream).await;
    }

    if xhttp_independent_enabled
        && multiprotocol_enabled
        && detect_xhttp_client(&client_stream).await?
    {
        return xhttp::handle_xhttp_client(client_stream, status, 22)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("XHTTP: {e}")));
    }

    if multiprotocol_enabled {
        return handle_multiprotocol_client(
            client_stream,
            status,
            ssh_only,
            hcr_enabled,
            bhttp_enabled,
            bhttp_backend,
        )
        .await;
    }

    if bhttp_independent_enabled {
        if let Some(route) =
            detect_independent_bhttp_route(&client_stream, hcr_enabled, bhttp_backend).await?
        {
            match route {
                MultiprotocolRoute::Bhttp { http_header_len } => {
                    println!("[BHTTP][IB] Sessão detectada; encaminhando para SSH:22");
                    return bhttp_server::handle_connection(
                        client_stream,
                        bhttp_backend,
                        http_header_len,
                    )
                    .await
                    .map_err(|e| Error::new(ErrorKind::Other, format!("BHTTP IB: {e}")));
                }
                MultiprotocolRoute::HcrRaw => {
                    println!("[HCR][IB] Frame detectado; encaminhando ao servidor oficial");
                    return tls::handle_hcr(client_stream)
                        .await
                        .map_err(|e| Error::new(ErrorKind::Other, format!("HCR: {e}")));
                }
                MultiprotocolRoute::HcrHttpUpgrade {
                    header_len,
                    response,
                } => {
                    println!("[HCR][IB] Upgrade HTTP /hcr detectado");
                    return handle_hcr_http_upgrade(client_stream, header_len, &response).await;
                }
                MultiprotocolRoute::Protocol(_) => {}
            }
        }
    }

    // Sem multiprotocolo, este seletor torna XHTTP um modo SSH independente.
    // Com multiprotocolo, só identifica explicitamente conexões XHTTP.
    if xhttp_independent_enabled
        && (!multiprotocol_enabled || detect_xhttp_client(&client_stream).await?)
    {
        return xhttp::handle_xhttp_client(client_stream, status, 22)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("XHTTP: {e}")));
    }

    if tls_enabled && peek_tls_client_hello(&client_stream).await? {
        println!("[TLS] ClientHello detectado; iniciando passthrough para SSH/VPN local");
        return tls::handle_tls(client_stream)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, e.to_string()));
    }

    if bypass_enabled {
        return handle_bypass_http_client(client_stream, status).await;
    }
    handle_client(client_stream, status, ssh_only).await
}

/// Consome o handshake HTTP marcado, responde 101 e preserva os frames HCR seguintes.
async fn handle_hcr_http_upgrade(
    mut client_stream: TcpStream,
    header_len: usize,
    response: &[u8],
) -> Result<(), Error> {
    let mut header = vec![0u8; header_len];
    client_stream.read_exact(&mut header).await?;
    client_stream.write_all(response).await?;
    client_stream.flush().await?;
    tls::handle_hcr(client_stream)
        .await
        .map_err(|e| Error::new(ErrorKind::Other, format!("HCR: {e}")))
}

async fn handle_multiprotocol_client(
    client_stream: TcpStream,
    status: &str,
    ssh_only: bool,
    hcr_enabled: bool,
    bhttp_enabled: bool,
    bhttp_backend: &bhttp_server::BhttpServer,
) -> Result<(), Error> {
    let route = detect_multiprotocol_route_with_bhttp(
        &client_stream,
        hcr_enabled,
        bhttp_enabled,
        bhttp_backend,
    )
    .await?;
    let detected = match route {
        MultiprotocolRoute::Bhttp { http_header_len } => {
            println!("[BHTTP] Sessão detectada na opção 7; encaminhando para SSH:22");
            return bhttp_server::handle_connection(client_stream, bhttp_backend, http_header_len)
                .await
                .map_err(|e| Error::new(ErrorKind::Other, format!("BHTTP: {e}")));
        }
        MultiprotocolRoute::HcrRaw => {
            println!("[HCR] Frame detectado no multiprotocolo; encaminhando ao servidor oficial");
            return tls::handle_hcr(client_stream)
                .await
                .map_err(|e| Error::new(ErrorKind::Other, format!("HCR: {e}")));
        }
        MultiprotocolRoute::HcrHttpUpgrade {
            header_len,
            response,
        } => {
            println!("[HCR] Upgrade HTTP /hcr detectado no multiprotocolo");
            return handle_hcr_http_upgrade(client_stream, header_len, &response).await;
        }
        MultiprotocolRoute::Protocol(detected) => detected,
    };
    // Tuning geral somente depois de descartar os caminhos HCR, para não
    // contaminar seus sockets com as opções agressivas de outros túneis.
    relay::tune_tcp_stream(&client_stream);
    println!("[MULTIPROTOCOLO] Detectado: {:?}", detected);

    match detected {
        Protocol::Socks4 => socks4::handle_socks4(client_stream)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("SOCKS4: {e}"))),
        Protocol::Socks5 => socks5::handle_socks5(client_stream)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("SOCKS5: {e}"))),
        Protocol::Hcr if hcr_enabled => tls::handle_hcr(client_stream)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("HCR: {e}"))),
        Protocol::Hcr => tcp_fallback::handle_tcp(client_stream)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("HCR desativado: {e}"))),
        Protocol::Tls => tls::handle_tls(client_stream)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("TLS passthrough: {e}"))),
        Protocol::WebSocket => websocket::handle_websocket(client_stream, status)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("WebSocket: {e}"))),
        Protocol::Security => security::handle_security(client_stream, status, ssh_only)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("SECURITY: {e}"))),
        Protocol::Http => handle_multiprotocol_http_client(client_stream, status, ssh_only).await,
        Protocol::SshDirect => ssh::handle_ssh_tunnel(client_stream, "127.0.0.1:22")
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("SSH direto: {e}"))),
        Protocol::Unknown => tcp_fallback::handle_tcp(client_stream)
            .await
            .map_err(|e| Error::new(ErrorKind::Other, format!("TCP fallback local: {e}"))),
    }
}

async fn detect_independent_bhttp_route(
    client_stream: &TcpStream,
    hcr_enabled: bool,
    bhttp_backend: &bhttp_server::BhttpServer,
) -> Result<Option<MultiprotocolRoute>, Error> {
    let first_byte_timeout = if hcr_enabled {
        Duration::from_millis(250)
    } else {
        Duration::from_millis(50)
    };
    let mut first_byte = [0u8; 1];
    match timeout(first_byte_timeout, client_stream.peek(&mut first_byte)).await {
        Ok(Ok(bytes)) if bytes > 0 => {}
        Ok(Ok(_)) | Err(_) => return Ok(None),
        Ok(Err(error)) => return Err(error),
    }

    detect_multiprotocol_route_with_bhttp(client_stream, hcr_enabled, true, bhttp_backend)
        .await
        .map(Some)
}

fn bypass_enabled_for_port(port: u16) -> bool {
    bypass_enabled_in(port, Path::new(BYPASS_DIR))
}

fn bypass_enabled_in(port: u16, directory: &Path) -> bool {
    directory
        .join(format!("bypass-http-ssh-{port}.enabled"))
        .is_file()
}

fn multiprotocol_enabled_for_port(port: u16) -> bool {
    multiprotocol_enabled_in(port, Path::new(BYPASS_DIR))
}

fn multiprotocol_enabled_in(port: u16, directory: &Path) -> bool {
    directory
        .join(format!("multiprotocol-{port}.enabled"))
        .is_file()
}

fn hcr_enabled_for_port(port: u16) -> bool {
    hcr_enabled_in(port, Path::new(BYPASS_DIR))
}

fn hcr_enabled_in(port: u16, directory: &Path) -> bool {
    directory.join(format!("hcr-{port}.enabled")).is_file()
}

fn bhttp_enabled_for_port(port: u16) -> bool {
    bhttp_enabled_in(port, Path::new(BYPASS_DIR))
}

fn bhttp_enabled_in(port: u16, directory: &Path) -> bool {
    directory.join(format!("bhttp-{port}.enabled")).is_file()
}

fn bhttp_independent_enabled_for_port(port: u16) -> bool {
    bhttp_independent_enabled_in(port, Path::new(BYPASS_DIR))
}

fn bhttp_independent_enabled_in(port: u16, directory: &Path) -> bool {
    directory
        .join(format!("bhttp-independent-{port}.enabled"))
        .is_file()
}

fn btun_independent_enabled_for_port(port: u16) -> bool {
    btun_independent_enabled_in(port, Path::new(BYPASS_DIR))
}

fn btun_independent_enabled_in(port: u16, directory: &Path) -> bool {
    directory
        .join(format!("btun-independent-{port}.enabled"))
        .is_file()
}

fn xhttp_independent_enabled_for_port(port: u16) -> bool {
    xhttp_independent_enabled_in(port, Path::new(BYPASS_DIR))
}

fn xhttp_independent_enabled_in(port: u16, directory: &Path) -> bool {
    directory
        .join(format!("xhttp-independent-{port}.enabled"))
        .is_file()
}

const BTUN_CLIENT_HELLO: &[u8] = b"DTUNNEL/1.1 CLIENT_HELLO\r\n";

/// Detecta o handshake BTUN sem consumi-lo; o backend local lê o fluxo completo.
/// O BTUN continua sendo um túnel IP/TUN. O endereço do sidecar é configurável
/// por BTUN_BACKEND_ADDR e, por padrão, usa 127.0.0.1:7300.
async fn detect_btun_client_hello(stream: &TcpStream) -> Result<bool, Error> {
    let mut buffer = [0u8; 16 * 1024];
    let deadline = tokio::time::Instant::now() + Duration::from_millis(120);
    loop {
        match timeout(Duration::from_millis(30), stream.peek(&mut buffer)).await {
            Ok(Ok(0)) => return Ok(false),
            Ok(Ok(length)) => {
                if buffer[..length]
                    .windows(BTUN_CLIENT_HELLO.len())
                    .any(|window| window == BTUN_CLIENT_HELLO)
                {
                    return Ok(true);
                }
                let possible_cover = buffer[0].is_ascii_uppercase();
                let possible_fragment = BTUN_CLIENT_HELLO.starts_with(&buffer[..length]);
                if !possible_cover && !possible_fragment {
                    return Ok(false);
                }
            }
            Ok(Err(error)) => return Err(error),
            Err(_) => {}
        }
        if tokio::time::Instant::now() >= deadline {
            return Ok(false);
        }
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
}

/// Só identifica XHTTP no multiprotocolo quando há TLS ou um endpoint XHTTP
/// explícito; a porta em modo independente encaminha os demais streams ao handler.
async fn detect_xhttp_client(stream: &TcpStream) -> Result<bool, Error> {
    let mut buffer = [0u8; 8192];
    let length = match timeout(Duration::from_millis(120), stream.peek(&mut buffer)).await {
        Ok(Ok(length)) => length,
        Ok(Err(error)) => return Err(error),
        Err(_) => return Ok(false),
    };
    if length == 0 {
        return Ok(false);
    }
    if buffer[0] == 0x16 {
        return Ok(true);
    }
    if !buffer[0].is_ascii_uppercase() {
        return Ok(false);
    }
    let request = String::from_utf8_lossy(&buffer[..length]).to_ascii_lowercase();
    Ok(request.contains("x-session-id:")
        || request.contains("/xhttp/")
        || request.contains("/ssh/"))
}

async fn relay_to_btun_backend(mut client_stream: TcpStream) -> Result<(), Error> {
    let address = env::var("BTUN_BACKEND_ADDR").unwrap_or_else(|_| "127.0.0.1:7300".to_string());
    relay_to_btun_backend_at(&mut client_stream, &address).await
}

async fn relay_to_btun_backend_at(
    client_stream: &mut TcpStream,
    address: &str,
) -> Result<(), Error> {
    let mut backend = timeout(Duration::from_secs(3), TcpStream::connect(&address))
        .await
        .map_err(|_| Error::new(ErrorKind::TimedOut, "timeout conectando backend BTUN"))??;
    relay::tune_tcp_stream(&backend);
    enable_quickack(&backend);
    println!("[BTUN] Handshake detectado; encaminhando ao backend TUN {address}");
    let _ = relay::copy_bidirectional(client_stream, &mut backend).await;
    Ok(())
}

/// BYPASS SSH_PROXY usa o mesmo handshake HTTP do AWProxy e força o backend SSH.
async fn handle_bypass_http_client(client_stream: TcpStream, status: &str) -> Result<(), Error> {
    println!("[BYPASS][HTTP] Encaminhando SSH para 127.0.0.1:22");
    handle_legacy_http_tunnel(client_stream, status, true, true).await
}

/// Handler original da opção 1, mantido sem as mudanças de multiprotocolo.
async fn handle_client(
    client_stream: TcpStream,
    status: &str,
    ssh_only: bool,
) -> Result<(), Error> {
    // Mantém na opção 01 o handshake legado do Azpro (101 <status>, seguido
    // de 200 <status>), sem interferir no dispatcher da opção 07.
    handle_legacy_http_tunnel(client_stream, status, ssh_only, false).await
}

async fn handle_multiprotocol_http_client(
    client_stream: TcpStream,
    status: &str,
    ssh_only: bool,
) -> Result<(), Error> {
    handle_multiprotocol_http_tunnel(client_stream, status, ssh_only).await
}

async fn handle_legacy_http_tunnel(
    mut client_stream: TcpStream,
    status: &str,
    ssh_only: bool,
    force_ssh: bool,
) -> Result<(), Error> {
    relay::tune_tcp_stream(&client_stream);
    client_stream
        .write_all(&http_status_response(101, status))
        .await?;
    client_stream.flush().await?;

    let mut initial_payload = [0u8; 1024];
    let _ = client_stream.read(&mut initial_payload).await?;
    client_stream
        .write_all(&http_legacy_followup(status))
        .await?;
    client_stream.flush().await?;

    let addr_proxy = if force_ssh || ssh_only {
        "127.0.0.1:22"
    } else {
        match timeout(Duration::from_secs(1), peek_stream(&client_stream)).await {
            Ok(Ok(data)) if data.contains("SSH") || data.is_empty() => "127.0.0.1:22",
            Ok(_) => "127.0.0.1:1194",
            Err(_) => "127.0.0.1:22",
        }
    };
    println!("[HTTP] Backend selecionado: {}", addr_proxy);
    relay_to_backend_legacy(client_stream, addr_proxy).await?;
    Ok(())
}

async fn handle_multiprotocol_http_tunnel(
    mut client_stream: TcpStream,
    status: &str,
    _ssh_only: bool,
) -> Result<(), Error> {
    relay::tune_tcp_stream(&client_stream);
    client_stream
        .write_all(&http_status_response(101, status))
        .await?;
    client_stream.flush().await?;

    // Remover somente o cabeçalho HTTP; bytes de túnel que cheguem junto
    // com ele precisam ser preservados para o backend SSH.
    let tunnel_payload = timeout(
        Duration::from_secs(3),
        read_http_preamble(&mut client_stream),
    )
    .await
    .map_err(|_| Error::new(ErrorKind::TimedOut, "timeout lendo preâmbulo HTTP"))??;

    let addr_proxy = "127.0.0.1:22";
    println!("[MULTIPROTOCOLO][HTTP] SSH_PROXY -> {}", addr_proxy);
    client_stream
        .write_all(&http_handshake_followup(status))
        .await?;
    client_stream.flush().await?;
    relay_to_backend(client_stream, addr_proxy, &tunnel_payload).await
}

fn http_status_response(code: u16, status: &str) -> Vec<u8> {
    format!("HTTP/1.1 {code} {status}\r\n\r\n").into_bytes()
}

#[cfg(target_os = "linux")]
fn enable_quickack(stream: &TcpStream) {
    let value: libc::c_int = 1;
    unsafe {
        libc::setsockopt(
            stream.as_raw_fd(),
            libc::IPPROTO_TCP,
            libc::TCP_QUICKACK,
            &value as *const _ as *const libc::c_void,
            std::mem::size_of_val(&value) as libc::socklen_t,
        );
    }
}

#[cfg(not(target_os = "linux"))]
fn enable_quickack(_stream: &TcpStream) {}

// A opção 7 usa a sequência multi-status esperada pelo cliente: o handler já
// enviou o primeiro 101 e o follow-up completa 101 + 200.
fn http_handshake_followup(status: &str) -> Vec<u8> {
    let mut response = http_status_response(101, status);
    response.extend_from_slice(&http_status_response(200, status));
    response
}

fn http_legacy_followup(status: &str) -> Vec<u8> {
    http_status_response(200, status)
}

async fn peek_stream(stream: &TcpStream) -> Result<String, Error> {
    let mut peek_buffer = vec![0; 8192];
    let bytes_peeked = stream.peek(&mut peek_buffer).await?;
    Ok(String::from_utf8_lossy(&peek_buffer[..bytes_peeked]).to_string())
}

async fn relay_to_backend_legacy(mut client_stream: TcpStream, addr: &str) -> Result<(), Error> {
    let mut server_stream = timeout(Duration::from_secs(3), TcpStream::connect(addr))
        .await
        .map_err(|_| Error::new(ErrorKind::TimedOut, "timeout conectando backend"))??;
    relay::tune_tcp_stream(&server_stream);
    enable_quickack(&server_stream);
    let _ = relay::copy_bidirectional(&mut client_stream, &mut server_stream).await;
    Ok(())
}

const MAX_HTTP_PREAMBLE: usize = 16 * 1024;
// Payloads com [split] podem chegar em escritas TCP separadas, especialmente
// em redes móveis. Aguarde os fragmentos seguintes antes de iniciar o relay.
// Igual ao Xpro: aguarda fragmentos do preâmbulo para não iniciar o relay
// antes de receber o payload que chega em escritas TCP separadas.
const HTTP_PREAMBLE_IDLE: Duration = Duration::from_millis(750);

async fn read_http_preamble(stream: &mut TcpStream) -> Result<Vec<u8>, Error> {
    let mut buffered = Vec::with_capacity(2048);
    let mut chunk = [0u8; 1024];
    loop {
        if let Some(payload) = strip_http_decoy_prefix(&buffered) {
            if !payload.is_empty() {
                return Ok(payload);
            }

            // Uma payload camuflada pode enviar vários pedidos em sequência.
            // Dê uma pequena janela para receber o próximo bloco antes de
            // iniciar o relay; assim nenhum GET/UNLOCK posterior chega ao sshd.
            match timeout(HTTP_PREAMBLE_IDLE, stream.read(&mut chunk)).await {
                Ok(Ok(read)) if read > 0 => buffered.extend_from_slice(&chunk[..read]),
                Ok(Ok(_)) | Ok(Err(_)) | Err(_) => return Ok(Vec::new()),
            }
            continue;
        }
        if buffered.len() >= MAX_HTTP_PREAMBLE {
            return Err(Error::new(
                ErrorKind::InvalidData,
                "preâmbulo HTTP muito grande",
            ));
        }
        let read = stream.read(&mut chunk).await?;
        if read == 0 {
            return Err(Error::new(
                ErrorKind::UnexpectedEof,
                "preâmbulo HTTP incompleto",
            ));
        }
        buffered.extend_from_slice(&chunk[..read]);
    }
}

fn strip_http_decoy_prefix(data: &[u8]) -> Option<Vec<u8>> {
    let mut offset = 0;
    let mut found_http = false;

    loop {
        while data
            .get(offset)
            .is_some_and(|byte| *byte == b'\r' || *byte == b'\n')
        {
            offset += 1;
        }
        if offset == data.len() {
            return found_http.then(Vec::new);
        }

        let remaining = &data[offset..];
        if !looks_like_http_request(remaining) {
            return found_http.then(|| remaining.to_vec());
        }

        let Some(header_end) = find_http_header_end(remaining) else {
            return None;
        };
        found_http = true;
        offset += header_end;
    }
}

fn looks_like_http_request(data: &[u8]) -> bool {
    let line_end = data.iter().position(|byte| *byte == b'\n');
    let line = match line_end {
        Some(end) => &data[..end],
        None => data,
    };
    let fields: Vec<&[u8]> = line
        .split(|byte| byte.is_ascii_whitespace())
        .filter(|field| !field.is_empty())
        .collect();
    fields.len() >= 3 && fields[2].starts_with(b"HTTP/")
}

fn find_http_header_end(data: &[u8]) -> Option<usize> {
    let crlf_end = data
        .windows(4)
        .position(|window| window == b"\r\n\r\n")
        .map(|position| position + 4);
    let lf_end = data
        .windows(2)
        .position(|window| window == b"\n\n")
        .map(|position| position + 2);
    match (crlf_end, lf_end) {
        (Some(crlf), Some(lf)) => Some(crlf.min(lf)),
        (Some(end), None) | (None, Some(end)) => Some(end),
        (None, None) => None,
    }
}

async fn relay_to_backend(
    mut client_stream: TcpStream,
    addr: &str,
    initial_payload: &[u8],
) -> Result<(), Error> {
    let mut server_stream = timeout(Duration::from_secs(3), TcpStream::connect(addr))
        .await
        .map_err(|_| Error::new(ErrorKind::TimedOut, "timeout conectando backend"))??;
    relay::tune_tcp_stream(&server_stream);
    enable_quickack(&server_stream);
    if !initial_payload.is_empty() {
        server_stream.write_all(initial_payload).await?;
    }
    let _ = relay::copy_bidirectional(&mut client_stream, &mut server_stream).await;
    Ok(())
}

async fn start_udp(port: u16, _status: &str) -> Result<(), Error> {
    let socket = UdpSocket::bind(format!("[::]:{}", port)).await?;
    let mut buf = [0u8; 2048];
    loop {
        let (len, addr) = socket.recv_from(&mut buf).await?;
        println!("[UDP] {} bytes de {}", len, addr);
    }
}

async fn peek_tls_client_hello(stream: &TcpStream) -> Result<bool, Error> {
    let mut first_byte = [0u8; 1];
    match timeout(Duration::from_millis(50), stream.peek(&mut first_byte)).await {
        Ok(Ok(bytes)) => Ok(bytes > 0 && first_byte[0] == 0x16),
        Ok(Err(error)) => Err(error),
        Err(_) => Ok(false),
    }
}

fn get_port() -> u16 {
    let args: Vec<String> = env::args().collect();
    for i in 1..args.len() {
        if (args[i] == "--port" || args[i] == "-p") && i + 1 < args.len() {
            return args[i + 1].parse().unwrap_or(80);
        }
    }
    80
}

fn get_quic_port() -> u16 {
    let args: Vec<String> = env::args().collect();
    for i in 1..args.len() {
        if args[i] == "--quic-port" && i + 1 < args.len() {
            return args[i + 1].parse().unwrap_or(8001);
        }
    }
    8001
}

fn get_status() -> String {
    let args: Vec<String> = env::args().collect();
    for i in 1..args.len() {
        if (args[i] == "--status" || args[i] == "-s") && i + 1 < args.len() {
            return args[i + 1].clone();
        }
    }
    "@Azpro".to_string()
}

fn has_arg(arg: &str) -> bool {
    env::args().any(|a| a == arg)
}

enum MultiprotocolRoute {
    Bhttp {
        http_header_len: Option<usize>,
    },
    HcrRaw,
    HcrHttpUpgrade {
        header_len: usize,
        response: Vec<u8>,
    },
    Protocol(Protocol),
}

async fn detect_multiprotocol_route(
    client_stream: &TcpStream,
    hcr_enabled: bool,
) -> Result<MultiprotocolRoute, Error> {
    let bhttp_backend = bhttp_server::BhttpServer::new("127.0.0.1:22");
    detect_multiprotocol_route_with_bhttp(client_stream, hcr_enabled, false, &bhttp_backend).await
}

async fn detect_multiprotocol_route_with_bhttp(
    client_stream: &TcpStream,
    hcr_enabled: bool,
    bhttp_enabled: bool,
    bhttp_backend: &bhttp_server::BhttpServer,
) -> Result<MultiprotocolRoute, Error> {
    let detected = protocol::detect_from_stream(client_stream).await?;
    if hcr_enabled && detected == Protocol::Hcr {
        return Ok(MultiprotocolRoute::HcrRaw);
    }
    // Probe BHP1 and the empty seq=0 registration have strong BHTTP markers.
    // Recognize them before the slow HCR fragment recheck; complete HCR frames
    // were already prioritized above, and later BHTTP requests use the SID.
    if bhttp_enabled
        && matches!(
            bhttp_server::detect_confident(client_stream, bhttp_backend).await?,
            bhttp_server::BhttpRoute::Raw
        )
    {
        return Ok(MultiprotocolRoute::Bhttp {
            http_header_len: None,
        });
    }
    // An explicit BHTTP marker wins over HCR HTTP markers in a shared
    // multiprotocol listener; unmarked HCR upgrades retain their route below.
    if bhttp_enabled && matches!(detected, Protocol::Http | Protocol::WebSocket) {
        if let bhttp_server::BhttpRoute::HttpUpgrade { header_len } =
            bhttp_server::detect_marked_http_upgrade(client_stream).await?
        {
            return Ok(MultiprotocolRoute::Bhttp {
                http_header_len: Some(header_len),
            });
        }
    }
    if hcr_enabled {
        match detected {
            Protocol::Http | Protocol::WebSocket => {
                match protocol::detect_hcr(client_stream).await? {
                    protocol::HcrMatch::Raw => return Ok(MultiprotocolRoute::HcrRaw),
                    protocol::HcrMatch::HttpUpgrade {
                        header_len,
                        response,
                    } => {
                        return Ok(MultiprotocolRoute::HcrHttpUpgrade {
                            header_len,
                            response,
                        });
                    }
                    protocol::HcrMatch::None => {}
                }
            }
            Protocol::Unknown => {
                // O dispatcher pode expirar antes de um frame cru terminar de
                // chegar. Só rechecamos uma assinatura binária HCR inequívoca;
                // 0x04/0x05 ficam de fora por serem prefixos compartilhados com
                // SOCKS4/5, e Unknowns comuns seguem no fallback original.
                let mut prefix = [0u8; 2];
                let bytes = client_stream.peek(&mut prefix).await?;
                let hcr_prefix = bytes == 2
                    && matches!(prefix[0], 0x01 | 0x02 | 0x03 | 0x06)
                    && prefix[1] == 0x01;
                if hcr_prefix
                    && matches!(
                        protocol::detect_hcr(client_stream).await?,
                        protocol::HcrMatch::Raw
                    )
                {
                    return Ok(MultiprotocolRoute::HcrRaw);
                }
            }
            _ => {}
        }
    }
    if bhttp_enabled {
        if detected == Protocol::Unknown
            && matches!(
                bhttp_server::detect_candidate(client_stream).await?,
                bhttp_server::BhttpRoute::Raw
            )
        {
            return Ok(MultiprotocolRoute::Bhttp {
                http_header_len: None,
            });
        }
    }
    Ok(MultiprotocolRoute::Protocol(detected))
}

#[cfg(test)]
mod tests {
    use super::{
        bhttp_enabled_in, bhttp_independent_enabled_in, btun_independent_enabled_in,
        bypass_enabled_in, detect_btun_client_hello, detect_independent_bhttp_route,
        detect_multiprotocol_route, detect_multiprotocol_route_with_bhttp, detect_xhttp_client,
        find_http_header_end, handle_client_protocol, hcr_enabled_in, http_handshake_followup,
        http_legacy_followup, http_status_response, multiprotocol_enabled_in,
        strip_http_decoy_prefix, xhttp_independent_enabled_in, MultiprotocolRoute, Protocol,
    };
    use std::path::Path;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::{TcpListener, TcpStream};
    use tokio::time::{timeout, Duration};

    #[test]
    fn per_port_markers_do_not_enable_other_ports_or_each_other() {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let directory = std::env::temp_dir().join(format!("azpro-markers-{unique}"));
        std::fs::create_dir_all(&directory).unwrap();
        std::fs::write(directory.join("multiprotocol-80.enabled"), b"").unwrap();

        assert!(multiprotocol_enabled_in(80, &directory));
        assert!(!multiprotocol_enabled_in(443, &directory));
        assert!(!hcr_enabled_in(80, &directory));
        assert!(!bhttp_enabled_in(80, &directory));
        assert!(!bhttp_independent_enabled_in(80, &directory));
        assert!(!bypass_enabled_in(80, &directory));
        std::fs::write(directory.join("hcr-80.enabled"), b"").unwrap();
        std::fs::write(directory.join("bhttp-80.enabled"), b"").unwrap();
        std::fs::write(directory.join("bhttp-independent-80.enabled"), b"").unwrap();
        assert!(hcr_enabled_in(80, &directory));
        assert!(bhttp_enabled_in(80, &directory));
        assert!(bhttp_independent_enabled_in(80, &directory));
        assert!(multiprotocol_enabled_in(80, &directory));
        assert!(!bhttp_independent_enabled_in(443, &directory));
        assert!(!hcr_enabled_in(443, &directory));
        std::fs::remove_dir_all(Path::new(&directory)).unwrap();
    }
    #[test]
    fn bhttp_independent_marker_does_not_enable_multiprotocol_or_legacy_bhttp() {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let directory = std::env::temp_dir().join(format!("xpro-bhttp-independent-{unique}"));
        std::fs::create_dir_all(&directory).unwrap();
        std::fs::write(directory.join("bhttp-independent-8080.enabled"), b"").unwrap();

        assert!(bhttp_independent_enabled_in(8080, &directory));
        assert!(!multiprotocol_enabled_in(8080, &directory));
        assert!(!bhttp_enabled_in(8080, &directory));

        std::fs::remove_dir_all(Path::new(&directory)).unwrap();
    }

    #[test]
    fn hcr_marker_alone_does_not_enable_multiprotocol() {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let directory = std::env::temp_dir().join(format!("azpro-hcr-only-{unique}"));
        std::fs::create_dir_all(&directory).unwrap();
        std::fs::write(directory.join("hcr-8080.enabled"), b"").unwrap();

        assert!(hcr_enabled_in(8080, &directory));
        assert!(!multiprotocol_enabled_in(8080, &directory));

        std::fs::remove_dir_all(Path::new(&directory)).unwrap();
    }

    #[test]
    fn btun_and_xhttp_independent_markers_do_not_enable_multiprotocol() {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let directory = std::env::temp_dir().join(format!("axpro-independent-{unique}"));
        std::fs::create_dir_all(&directory).unwrap();
        std::fs::write(directory.join("btun-independent-8080.enabled"), b"").unwrap();
        assert!(btun_independent_enabled_in(8080, &directory));
        assert!(!xhttp_independent_enabled_in(8080, &directory));
        assert!(!multiprotocol_enabled_in(8080, &directory));

        std::fs::write(directory.join("xhttp-independent-8080.enabled"), b"").unwrap();
        assert!(xhttp_independent_enabled_in(8080, &directory));
        assert!(btun_independent_enabled_in(8080, &directory));
        assert!(!multiprotocol_enabled_in(8080, &directory));
        assert!(!btun_independent_enabled_in(443, &directory));
        assert!(!xhttp_independent_enabled_in(443, &directory));
        std::fs::remove_dir_all(Path::new(&directory)).unwrap();
    }

    #[tokio::test]
    async fn independent_detectors_recognize_btun_and_xhttp_signatures() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(super::BTUN_CLIENT_HELLO).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        assert!(detect_btun_client_hello(&server).await.unwrap());
        client.await.unwrap();

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream
                .write_all(b"GET /xhttp/session-1 HTTP/1.1\\r\\nHost: test\\r\\n\\r\\n")
                .await
                .unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        assert!(detect_xhttp_client(&server).await.unwrap());
        client.await.unwrap();
    }

    #[tokio::test]
    async fn btun_relay_forwards_handshake_to_configured_backend() {
        let backend_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let backend_address = backend_listener.local_addr().unwrap();
        let backend = tokio::spawn(async move {
            let (mut stream, _) = backend_listener.accept().await.unwrap();
            let mut hello = vec![0; super::BTUN_CLIENT_HELLO.len()];
            stream.read_exact(&mut hello).await.unwrap();
            assert_eq!(hello, super::BTUN_CLIENT_HELLO);
            stream.write_all(b"BTUN-SERVER-READY").await.unwrap();
        });

        let ingress_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let ingress_address = ingress_listener.local_addr().unwrap();
        let ingress = tokio::spawn(async move {
            let (mut client, _) = ingress_listener.accept().await.unwrap();
            super::relay_to_btun_backend_at(&mut client, &backend_address.to_string())
                .await
                .unwrap();
        });

        let mut client = TcpStream::connect(ingress_address).await.unwrap();
        client.write_all(super::BTUN_CLIENT_HELLO).await.unwrap();
        client.shutdown().await.unwrap();
        let mut response = vec![0; b"BTUN-SERVER-READY".len()];
        timeout(Duration::from_secs(2), client.read_exact(&mut response))
            .await
            .expect("o relay deve devolver bytes do backend BTUN")
            .unwrap();
        assert_eq!(response, b"BTUN-SERVER-READY");
        ingress.await.unwrap();
        backend.await.unwrap();
    }

    #[test]
    fn configured_status_is_used_for_each_http_handshake_response() {
        assert_eq!(
            http_status_response(101, "@Azpro"),
            b"HTTP/1.1 101 @Azpro\r\n\r\n"
        );
        assert_eq!(
            http_status_response(200, "@Azpro"),
            b"HTTP/1.1 200 @Azpro\r\n\r\n"
        );
    }

    #[test]
    fn option_seven_handshake_keeps_multi_status_after_the_initial_101() {
        let mut handshake = http_status_response(101, "Aznet");
        handshake.extend_from_slice(&http_handshake_followup("Aznet"));
        assert_eq!(
            handshake,
            b"HTTP/1.1 101 Aznet\r\n\r\nHTTP/1.1 101 Aznet\r\n\r\nHTTP/1.1 200 Aznet\r\n\r\n"
        );
    }

    #[test]
    fn option_one_uses_azpro_legacy_101_then_200_handshake() {
        assert_eq!(
            http_status_response(101, "Aznet"),
            b"HTTP/1.1 101 Aznet\r\n\r\n"
        );
        assert_eq!(http_legacy_followup("Aznet"), b"HTTP/1.1 200 Aznet\r\n\r\n");
    }
    #[tokio::test]
    async fn hcr_enabled_option_one_sends_101_before_client_payload() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let bhttp_backend = super::bhttp_server::BhttpServer::new("127.0.0.1:22");
        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let _ = handle_client_protocol(
                stream,
                "@Azpro",
                true,
                false,
                false,
                true,
                false,
                false,
                false,
                false,
                false,
                &bhttp_backend,
            )
            .await;
        });

        let mut client = TcpStream::connect(address).await.unwrap();
        let mut response = [0u8; 64];
        let bytes = timeout(Duration::from_millis(500), client.read(&mut response))
            .await
            .expect("a opção 1 deve responder antes do payload HCR")
            .unwrap();
        assert!(response[..bytes].starts_with(b"HTTP/1.1 101 @Azpro\r\n\r\n"));

        drop(client);
        server.abort();
        let _ = server.await;
    }

    #[tokio::test]
    async fn independent_bhttp_with_hcr_preserves_option_one_server_first_handshake() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let bhttp_backend = super::bhttp_server::BhttpServer::new("127.0.0.1:22");
        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let _ = handle_client_protocol(
                stream,
                "@Xpro",
                true,
                false,
                false,
                true,
                false,
                true,
                true,
                false,
                false,
                &bhttp_backend,
            )
            .await;
        });

        let mut client = TcpStream::connect(address).await.unwrap();
        let mut response = [0u8; 64];
        let bytes = timeout(Duration::from_millis(600), client.read(&mut response))
            .await
            .expect("IB + HCR deve preservar o handshake server-first da opção 1")
            .unwrap();
        assert!(response[..bytes].starts_with(b"HTTP/1.1 101 @Xpro\r\n\r\n"));

        drop(client);
        server.abort();
        let _ = server.await;
    }

    #[tokio::test]
    async fn independent_bhttp_routes_bhttp_and_keeps_hcr_priority_without_multiprotocol() {
        let bhttp_backend = super::bhttp_server::BhttpServer::new("127.0.0.1:22");
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            let mut registration = vec![1u8];
            registration.extend_from_slice(&[1u8; 16]);
            registration.extend_from_slice(&0u64.to_be_bytes());
            registration.extend_from_slice(&0u32.to_be_bytes());
            stream.write_all(&registration).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        let route = timeout(
            Duration::from_secs(2),
            detect_independent_bhttp_route(&server, true, &bhttp_backend),
        )
        .await
        .expect("IB deve reconhecer BHTTP sem ativar o dispatcher multiprotocolo")
        .unwrap()
        .unwrap();
        assert!(matches!(
            route,
            MultiprotocolRoute::Bhttp {
                http_header_len: None
            }
        ));
        client.await.unwrap();

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let mut hcr = vec![0u8; 62];
        hcr[0] = 1;
        hcr[1] = 1;
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(&hcr).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        let route = detect_independent_bhttp_route(&server, true, &bhttp_backend)
            .await
            .unwrap()
            .unwrap();
        assert!(matches!(route, MultiprotocolRoute::HcrRaw));
        client.await.unwrap();
    }

    #[tokio::test]
    async fn multiprotocol_with_hcr_routes_late_marked_upgrade_to_hcr() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let request = b"GET /hcr HTTP/1.1\r\nHost: vps\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nX-AzPro-HCR: 1\r\n\r\n".to_vec();
        let expected_request = request.clone();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            tokio::time::sleep(Duration::from_millis(400)).await;
            stream.write_all(&request).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();

        let route = timeout(
            Duration::from_secs(2),
            detect_multiprotocol_route(&server, true),
        )
        .await
        .expect("a opção 7 deve classificar o HCR que chega após a sondagem inicial")
        .unwrap();
        match route {
            MultiprotocolRoute::HcrHttpUpgrade {
                header_len,
                response,
            } => {
                assert_eq!(header_len, expected_request.len());
                assert!(String::from_utf8(response)
                    .unwrap()
                    .contains("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo="));
                let mut peeked = vec![0u8; expected_request.len()];
                let bytes = server.peek(&mut peeked).await.unwrap();
                assert_eq!(&peeked[..bytes], expected_request.as_slice());
            }
            _ => panic!("upgrade HCR tardio não foi roteado para o backend HCR"),
        }
        client.await.unwrap();
    }

    #[tokio::test]
    async fn multiprotocol_with_bhttp_routes_registered_sessions_and_keeps_hcr_priority() {
        let bhttp_backend = super::bhttp_server::BhttpServer::new("127.0.0.1:22");
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let sid = [1u8; 16];
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            let mut registration = vec![1u8];
            registration.extend_from_slice(&sid);
            registration.extend_from_slice(&0u64.to_be_bytes());
            registration.extend_from_slice(&0u32.to_be_bytes());
            stream.write_all(&registration).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        let route = timeout(
            Duration::from_secs(2),
            detect_multiprotocol_route_with_bhttp(&server, true, true, &bhttp_backend),
        )
        .await
        .expect("registro BHTTP não deve cair na espera longa do HCR")
        .unwrap();
        assert!(matches!(
            route,
            MultiprotocolRoute::Bhttp {
                http_header_len: None
            }
        ));
        client.await.unwrap();

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let mut hcr = vec![0u8; 62];
        hcr[0] = 1;
        hcr[1] = 1;
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(&hcr).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        let route = detect_multiprotocol_route_with_bhttp(&server, true, true, &bhttp_backend)
            .await
            .unwrap();
        assert!(matches!(route, MultiprotocolRoute::HcrRaw));
        client.await.unwrap();
    }

    #[tokio::test]
    async fn explicit_bhttp_marker_wins_over_hcr_http_markers() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let request = b"GET /hcr HTTP/1.1\r\nHost: vps\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nX-AzPro-HCR: 1\r\nX-BHTTP: bhttp\r\n\r\n".to_vec();
        let expected_len = request.len();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(&request).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        let bhttp_backend = super::bhttp_server::BhttpServer::new("127.0.0.1:22");

        let route = detect_multiprotocol_route_with_bhttp(&server, true, true, &bhttp_backend)
            .await
            .unwrap();
        assert!(matches!(
            route,
            MultiprotocolRoute::Bhttp {
                http_header_len: Some(header_len)
            } if header_len == expected_len
        ));
        client.await.unwrap();
    }

    #[tokio::test]
    async fn multiprotocol_with_hcr_keeps_ordinary_websocket_on_websocket_route() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let request = b"GET /ws HTTP/1.1\r\nHost: vps\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n".to_vec();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(&request).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();

        let route = detect_multiprotocol_route(&server, true).await.unwrap();
        assert!(matches!(
            route,
            MultiprotocolRoute::Protocol(Protocol::WebSocket)
        ));
        client.await.unwrap();
    }

    #[tokio::test]
    async fn multiprotocol_with_bhttp_keeps_unmarked_websocket_on_websocket_route() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let request = b"GET /ws HTTP/1.1\r\nHost: vps\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n".to_vec();
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(&request).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        let bhttp_backend = super::bhttp_server::BhttpServer::new("127.0.0.1:22");

        let route = detect_multiprotocol_route_with_bhttp(&server, true, true, &bhttp_backend)
            .await
            .unwrap();
        assert!(matches!(
            route,
            MultiprotocolRoute::Protocol(Protocol::WebSocket)
        ));
        client.await.unwrap();
    }

    #[tokio::test]
    async fn multiprotocol_with_bhttp_does_not_steal_long_socks4_requests() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let mut request = vec![4, 1, 0, 80, 127, 0, 0, 1];
        request.extend(std::iter::repeat(b'u').take(32));
        request.push(0);
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(&request).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();
        let bhttp_backend = super::bhttp_server::BhttpServer::new("127.0.0.1:22");

        let route = detect_multiprotocol_route_with_bhttp(&server, true, true, &bhttp_backend)
            .await
            .unwrap();
        assert!(matches!(
            route,
            MultiprotocolRoute::Protocol(Protocol::Socks4)
        ));
        client.await.unwrap();
    }

    #[tokio::test]
    async fn multiprotocol_with_hcr_routes_raw_frames_to_hcr() {
        for opcode in 1..=6 {
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address = listener.local_addr().unwrap();
            let mut frame = vec![0u8; 62]; // Cabeçalho HCR de 62 bytes.
            frame[0] = opcode;
            frame[1] = 1;
            let client = tokio::spawn(async move {
                let mut stream = TcpStream::connect(address).await.unwrap();
                stream.write_all(&frame).await.unwrap();
            });
            let (server, _) = listener.accept().await.unwrap();

            let route = detect_multiprotocol_route(&server, true).await.unwrap();
            assert!(
                matches!(route, MultiprotocolRoute::HcrRaw),
                "opcode {opcode}"
            );
            client.await.unwrap();
        }
    }

    #[tokio::test]
    async fn multiprotocol_with_hcr_routes_fragmented_raw_frames_after_dispatch_timeout() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let mut frame = vec![0u8; 62];
        frame[0] = 1;
        frame[1] = 1;
        let client = tokio::spawn(async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            stream.write_all(&frame[..2]).await.unwrap();
            tokio::time::sleep(Duration::from_millis(1_000)).await;
            stream.write_all(&frame[2..]).await.unwrap();
        });
        let (server, _) = listener.accept().await.unwrap();

        let route = timeout(
            Duration::from_secs(3),
            detect_multiprotocol_route(&server, true),
        )
        .await
        .expect("frame HCR fragmentado não deve cair no fallback ao expirar a detecção inicial")
        .unwrap();
        assert!(matches!(route, MultiprotocolRoute::HcrRaw));
        client.await.unwrap();
    }

    #[tokio::test]
    async fn multiprotocol_with_hcr_does_not_block_socks4_or_socks5() {
        let cases: [(&[u8], Protocol); 2] = [
            (
                b"\x04\x01\x00\x50\x7f\x00\x00\x01user\x00",
                Protocol::Socks4,
            ),
            (b"\x05\x01\x00", Protocol::Socks5),
        ];
        for (request, expected) in cases {
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address = listener.local_addr().unwrap();
            let request = request.to_vec();
            let client = tokio::spawn(async move {
                let mut stream = TcpStream::connect(address).await.unwrap();
                stream.write_all(&request).await.unwrap();
            });
            let (server, _) = listener.accept().await.unwrap();

            let route = timeout(
                Duration::from_secs(2),
                detect_multiprotocol_route(&server, true),
            )
            .await
            .expect("SOCKS não deve esperar pelo cabeçalho HCR de 62 bytes")
            .unwrap();
            assert!(
                matches!(route, MultiprotocolRoute::Protocol(protocol) if protocol == expected)
            );
            client.await.unwrap();
        }
    }

    #[test]
    fn http_preamble_boundary_preserves_coalesced_ssh_payload() {
        let data = b"CONNECT tunnel HTTP/1.1\r\nHost: example\r\n\r\nSSH-2.0-client";
        let end = find_http_header_end(data).unwrap();
        assert_eq!(
            &data[..end],
            b"CONNECT tunnel HTTP/1.1\r\nHost: example\r\n\r\n"
        );
        assert_eq!(&data[end..], b"SSH-2.0-client");
    }

    #[test]
    fn strips_multiple_crlf_and_lf_http_decoys_before_ssh_payload() {
        let payload = b"GET / HTTP/1.1\r\nHost: example\r\n\r\nGET- / HTTP/1.1\r\nHost: example\r\n\r\nGET / HTTP/1.1\r\nHost:\r\nConnection: Upgrade:\r\nUpgrade: Websocket\r\n\r\n\nUNLOCK / HTTP/1.1\nHost: example\nContent-Length: 9999999999999\n\nSSH-2.0-client";
        assert_eq!(strip_http_decoy_prefix(payload).unwrap(), b"SSH-2.0-client");
    }

    #[test]
    fn keeps_binary_payload_after_http_decoys() {
        let payload = b"GET / HTTP/1.1\r\nHost: example\r\n\r\n\0\0\0\x1cssh";
        assert_eq!(strip_http_decoy_prefix(payload).unwrap(), b"\0\0\0\x1cssh");
    }

    #[test]
    fn waits_for_the_end_of_an_incomplete_http_decoy() {
        assert!(strip_http_decoy_prefix(b"GET / HTTP/1.1\r\nHost: example\r\n").is_none());
    }
}
