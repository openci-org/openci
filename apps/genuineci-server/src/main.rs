use std::{env, error::Error, net::Ipv4Addr, time::Duration};

use axum::{
    Router,
    extract::{MatchedPath, Request},
    http::StatusCode,
    response::Response,
    routing::get,
};
use tokio::net::TcpListener;
use tower_http::trace::TraceLayer;
use tracing::{Span, info, info_span};

#[tokio::main]
async fn main() -> Result<(), Box<dyn Error>> {
    tracing_subscriber::fmt()
        .json()
        .flatten_event(true)
        .with_span_list(false)
        .init();

    let port = match env::var("PORT") {
        Ok(value) => value.parse::<u16>().map_err(|_| "invalid PORT")?,
        Err(env::VarError::NotPresent) => 8080,
        Err(err) => return Err(err.into()),
    };
    let listener = TcpListener::bind((Ipv4Addr::UNSPECIFIED, port)).await?;
    let addr = listener.local_addr()?;
    info!(address = %addr.ip(), port = addr.port(), "server started");
    axum::serve(listener, app()).await?;
    Ok(())
}

fn app() -> Router {
    let trace = TraceLayer::new_for_http()
        .make_span_with(|request: &Request| {
            // Only log the route template, never the raw URI or query string.
            let route = request
                .extensions()
                .get::<MatchedPath>()
                .map_or("unmatched", MatchedPath::as_str);
            info_span!("http_request", method = %request.method(), route)
        })
        .on_response(|response: &Response, latency: Duration, _: &Span| {
            info!(
                status = response.status().as_u16(),
                latency_ms = latency.as_secs_f64() * 1000.0,
                "request completed"
            );
        });

    Router::new()
        .route("/health", get(|| async { StatusCode::OK }))
        .layer(trace)
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{body::Body, http::Request};
    use tower::ServiceExt;

    #[tokio::test]
    async fn health_returns_ok() {
        let request = Request::get("/health").body(Body::empty()).unwrap();
        let response = app().oneshot(request).await.unwrap();

        assert_eq!(response.status(), StatusCode::OK);
    }
}
