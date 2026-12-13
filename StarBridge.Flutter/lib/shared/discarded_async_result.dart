/// Control flow for a completion whose UI owner has already been replaced.
/// Consumers must not present an error, retry a write or publish that result.
abstract interface class DiscardedAsyncResult implements Exception {}
