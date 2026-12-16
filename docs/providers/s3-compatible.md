# S3-compatible storage

An S3-compatible connection exposes one bucket in Finder. FreeMount uses the
shared object-storage backend described in [architecture.md](../architecture.md).
Finder and service validation for S3-compatible storage remain pending; choosing
a provider in the form does not mean that service has been verified.

## Set up a connection

1. Choose S3-compatible storage and enter a connection name. Select the service
   provider, or choose Other / S3-compatible.
2. Enter the service's endpoint URL and, if required, its region. Use HTTPS to
   protect credentials and file contents in transit. HTTP sends both unencrypted.
3. Enter an access key ID and secret access key. Add a session token when using
   temporary credentials. FreeMount stores credentials in the macOS Keychain.
4. Enter the bucket name or use Discover Buckets. Discovery is optional, so you
   can enter a known bucket when account-wide listing is unavailable.
5. Test the connection, choose whether it should connect automatically or be
   read-only, then select Save & Connect. The test checks bucket listing access;
   it does not verify write permissions. Changing connection details requires a
   new successful test before saving.

Temporary credentials are not renewed automatically. Replace them in the
connection details when they expire; replacement checks bucket access before
saving the new credentials.

## File operations and limits

Moving files or folders copies the objects first and checks comparable object
checksums and complete inventories before deleting the source. If the required
verification is unavailable or fails, source cleanup does not proceed. A later
interruption can leave source items and a partial destination for manual review.
These checks are best effort against concurrent external writers. See
[architecture.md](../architecture.md) for the shared reliability limits.
