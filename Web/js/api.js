export class ConnectionError extends Error {
  constructor(code) {
    super(code);
    this.code = code;
  }
}

/** Codes and keys go in the body. An address can end up in histories and logs. */
export async function ask(path, body, fetcher = fetch) {
  let response;
  try {
    response = await fetcher(path, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(10000),
    });
  } catch {
    throw new ConnectionError("unreachable");
  }
  const answer = await response.json().catch(() => ({}));
  if (!response.ok) throw new ConnectionError(answer.error ?? "failed");
  return answer;
}
