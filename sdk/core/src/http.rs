//! The SDK's HTTP transport (D141): a blocking JSON client over the existing
//! Veritra API. Request and response bodies are never logged or put in an
//! error; errors carry only the status class and the server's fixed error
//! code.

use std::io::Read as _;
use std::time::Duration;

use serde_json::Value;

use crate::SdkError;

/// Largest response body the SDK reads (a sync page of 200 events with
/// ciphertexts stays far below it).
const MAX_RESPONSE_BYTES: u64 = 32 * 1024 * 1024;

/// A validated server base URL: HTTPS, or `http://` only to a loopback host
/// in a demo build (D12).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ServerUrl(String);

impl ServerUrl {
    pub fn parse(raw: &str) -> Result<Self, SdkError> {
        const BAD: SdkError =
            SdkError::InvalidArgument("server URL must be https, or http to loopback");
        let trimmed = raw.trim_end_matches('/');
        let (scheme, rest) = trimmed.split_once("://").ok_or(BAD)?;
        let host_port = rest.split('/').next().unwrap_or_default();
        if host_port.is_empty() || rest.contains(['?', '#', '@']) || rest.contains('/') {
            return Err(BAD);
        }
        let host = if let Some(stripped) = host_port.strip_prefix('[') {
            stripped.split(']').next().unwrap_or_default()
        } else {
            host_port.split(':').next().unwrap_or_default()
        };
        match scheme {
            "https" => {}
            "http" if matches!(host, "127.0.0.1" | "localhost" | "::1") => {}
            _ => return Err(BAD),
        }
        Ok(Self(trimmed.to_owned()))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

/// A JSON client bound to one server, with an optional bearer token.
pub struct Client {
    agent: ureq::Agent,
    base: ServerUrl,
    token: Option<String>,
}

impl std::fmt::Debug for Client {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        // Never print the token.
        f.debug_struct("Client")
            .field("base", &self.base)
            .field("token", &self.token.as_ref().map(|_| "<set>"))
            .finish()
    }
}

impl Client {
    pub fn new(base: ServerUrl) -> Self {
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(10))
            .timeout(Duration::from_secs(60))
            .redirects(0)
            .user_agent("veritra-sdk")
            .build();
        Self {
            agent,
            base,
            token: None,
        }
    }

    pub fn base(&self) -> &ServerUrl {
        &self.base
    }

    pub fn set_token(&mut self, token: Option<String>) {
        self.token = token;
    }

    pub fn has_token(&self) -> bool {
        self.token.is_some()
    }

    pub fn get(&self, path_and_query: &str) -> Result<Value, SdkError> {
        self.send("GET", path_and_query, None)
    }

    pub fn post(&self, path: &str, body: &Value) -> Result<Value, SdkError> {
        self.send("POST", path, Some(body))
    }

    pub fn delete(&self, path: &str) -> Result<Value, SdkError> {
        self.send("DELETE", path, None)
    }

    fn send(&self, method: &str, path: &str, body: Option<&Value>) -> Result<Value, SdkError> {
        debug_assert!(path.starts_with("/api/v1/") || path == "/healthz");
        let mut request = self
            .agent
            .request(method, &format!("{}{path}", self.base.as_str()))
            .set("Accept", "application/json");
        if let Some(token) = &self.token {
            request = request.set("Authorization", &format!("Bearer {token}"));
        }
        let result = match body {
            Some(body) => request
                .set("Content-Type", "application/json")
                .send_string(&body.to_string()),
            None => request.call(),
        };
        match result {
            Ok(response) => read_json(response),
            Err(ureq::Error::Status(status, response)) => Err(status_error(status, response)),
            Err(ureq::Error::Transport(_)) => Err(SdkError::Network { retryable: true }),
        }
    }
}

fn read_body(response: ureq::Response) -> Result<Vec<u8>, SdkError> {
    let mut bytes = Vec::new();
    response
        .into_reader()
        .take(MAX_RESPONSE_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| SdkError::Network { retryable: true })?;
    if bytes.len() as u64 > MAX_RESPONSE_BYTES {
        return Err(SdkError::Network { retryable: false });
    }
    Ok(bytes)
}

fn read_json(response: ureq::Response) -> Result<Value, SdkError> {
    let bytes = read_body(response)?;
    if bytes.is_empty() {
        return Ok(Value::Null);
    }
    serde_json::from_slice(&bytes).map_err(|_| SdkError::Network { retryable: false })
}

/// The server's fixed error code: a short identifier, never echoed input.
fn error_code(response: ureq::Response) -> String {
    let code = read_body(response)
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
        .and_then(|value| {
            value
                .get("error")
                .and_then(Value::as_str)
                .map(str::to_owned)
        })
        .unwrap_or_default();
    if !code.is_empty()
        && code.len() <= 64
        && code
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
    {
        code
    } else {
        String::from("unknown")
    }
}

fn status_error(status: u16, response: ureq::Response) -> SdkError {
    let retry_after = response
        .header("Retry-After")
        .and_then(|value| value.trim().parse::<u64>().ok())
        .unwrap_or(1);
    match status {
        401 => SdkError::Unauthorized,
        429 => SdkError::RateLimited {
            retry_after_seconds: retry_after.clamp(1, 3600),
        },
        500..=599 => SdkError::Network { retryable: true },
        _ => {
            let code = error_code(response);
            match (status, code.as_str()) {
                (403, "recent_auth_required") => SdkError::RecentAuthRequired,
                (409, "device_recovery_required" | "full_resync_required") => {
                    SdkError::RecoveryRequired
                }
                _ => SdkError::Rejected { status, code },
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn server_url_rules() {
        assert!(ServerUrl::parse("https://chat.example.org").is_ok());
        assert!(ServerUrl::parse("https://chat.example.org/").is_ok());
        assert!(ServerUrl::parse("http://127.0.0.1:8080").is_ok());
        assert!(ServerUrl::parse("http://localhost:8080").is_ok());
        assert!(ServerUrl::parse("http://[::1]:8080").is_ok());
        for bad in [
            "http://chat.example.org",
            "http://127.0.0.1.example.org",
            "ftp://x",
            "https://user@host",
            "https://host/path",
            "https://host?x",
            "chat.example.org",
            "https://",
        ] {
            assert!(ServerUrl::parse(bad).is_err(), "{bad}");
        }
    }
}
