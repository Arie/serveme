//! WebSocket echo server behind /ping, which the ping page measures latency with.

use std::env;
use std::io;

use axum::Router;
use axum::extract::ws::rejection::WebSocketUpgradeRejection;
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::serve::ListenerExt;
use tokio::net::TcpListener;
use tokio::signal::unix::{SignalKind, signal};

const MAX_MESSAGE_BYTES: usize = 4096;

#[tokio::main(flavor = "current_thread")]
async fn main() -> io::Result<()> {
    let host = env::var("BIND_ADDRESS").unwrap_or_else(|_| "0.0.0.0".into());
    let port = env::var("BIND_PORT").unwrap_or_else(|_| "8083".into());
    let listener = TcpListener::bind(format!("{host}:{port}")).await?;
    println!("ws-echo listening on {}", listener.local_addr()?);

    // PID 1 in a container ignores signals it has no handler for.
    let mut terminate = signal(SignalKind::terminate())?;
    let mut interrupt = signal(SignalKind::interrupt())?;
    tokio::select! {
        result = serve(listener) => result,
        _ = terminate.recv() => Ok(()),
        _ = interrupt.recv() => Ok(()),
    }
}

async fn serve(listener: TcpListener) -> io::Result<()> {
    let app = Router::new()
        .route("/health", get(|| async { "ok" }))
        // Caddy forwards /ping as is, kamal-proxy strips it.
        .fallback(upgrade);
    // Nagle's algorithm would add to the latency being measured.
    let listener = listener.tap_io(|stream| {
        let _ = stream.set_nodelay(true);
    });
    axum::serve(listener, app).await
}

async fn upgrade(upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>) -> Response {
    match upgrade {
        Ok(upgrade) => upgrade
            // The default reserves 128 KiB for every client.
            .read_buffer_size(MAX_MESSAGE_BYTES)
            .max_message_size(MAX_MESSAGE_BYTES)
            .max_frame_size(MAX_MESSAGE_BYTES)
            .on_upgrade(echo),
        Err(_) => (StatusCode::UPGRADE_REQUIRED, "Upgrade Required").into_response(),
    }
}

async fn echo(mut socket: WebSocket) {
    while let Some(Ok(message)) = socket.recv().await {
        if matches!(message, Message::Text(_) | Message::Binary(_))
            && socket.send(message).await.is_err()
        {
            return;
        }
    }
}

#[cfg(test)]
mod tests {
    use std::net::SocketAddr;
    use std::time::Duration;

    use futures_util::{SinkExt, StreamExt};
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpStream;
    use tokio::time::timeout;
    use tokio_tungstenite::tungstenite::Message;
    use tokio_tungstenite::{MaybeTlsStream, WebSocketStream, connect_async};

    use super::*;

    async fn start() -> SocketAddr {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(serve(listener));
        address
    }

    async fn connect(
        address: SocketAddr,
        path: &str,
    ) -> WebSocketStream<MaybeTlsStream<TcpStream>> {
        connect_async(format!("ws://{address}{path}"))
            .await
            .unwrap()
            .0
    }

    async fn http_get(address: SocketAddr, path: &str) -> String {
        let mut stream = TcpStream::connect(address).await.unwrap();
        let request = format!("GET {path} HTTP/1.1\r\nHost: test\r\nConnection: close\r\n\r\n");
        stream.write_all(request.as_bytes()).await.unwrap();
        let mut response = String::new();
        stream.read_to_string(&mut response).await.unwrap();
        response
    }

    #[tokio::test]
    async fn health_answers_ok() {
        let response = http_get(start().await, "/health").await;
        assert!(response.starts_with("HTTP/1.1 200 "), "{response}");
        assert!(response.ends_with("\r\n\r\nok"), "{response}");
    }

    #[tokio::test]
    async fn plain_http_is_told_to_upgrade() {
        let response = http_get(start().await, "/ping").await;
        assert!(response.starts_with("HTTP/1.1 426 "), "{response}");
    }

    #[tokio::test]
    async fn echoes_text_and_binary_on_any_path() {
        let address = start().await;
        for path in ["/", "/ping"] {
            let mut socket = connect(address, path).await;
            for message in [Message::text("ping"), Message::binary(vec![0, 159, 255])] {
                socket.send(message.clone()).await.unwrap();
                assert_eq!(socket.next().await.unwrap().unwrap(), message);
            }
        }
    }

    #[tokio::test]
    async fn answers_a_ping_frame() {
        let mut socket = connect(start().await, "/").await;
        socket.send(Message::Ping("x".into())).await.unwrap();
        let answer = timeout(Duration::from_secs(5), socket.next())
            .await
            .unwrap();
        assert_eq!(answer.unwrap().unwrap(), Message::Pong("x".into()));
    }

    #[tokio::test]
    async fn drops_a_client_that_sends_too_much() {
        let mut socket = connect(start().await, "/").await;
        let _ = socket
            .send(Message::binary(vec![0; MAX_MESSAGE_BYTES + 1]))
            .await;
        let answer = timeout(Duration::from_secs(5), socket.next())
            .await
            .unwrap();
        assert!(
            !matches!(answer, Some(Ok(Message::Binary(_)))),
            "{answer:?}"
        );
    }
}
