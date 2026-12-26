# 1.1.1-rc2
- Retry transient GET read/write, connection, TLS and overall timeouts; reset partial file before retry.
- Restream-specific idle timeout 45 seconds; TLS 15 seconds. Certificate verification unchanged.
- Clear OpenSSL thread error queue before SSL operations.
- Move final audio file copy off UI thread, discard stale files.
- Log transport status and elapsed time.
- Host HTTP utility and worker tests passed. iOS build and device playback not verified.
