Future<String> createBisyncWorkdir(String pairId) {
  throw UnsupportedError(
    'Two-way folder sync needs a writable local workdir and is not available '
    'in this runtime.',
  );
}
