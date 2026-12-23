import {
  type Note,
  OneRPCRefused,
  type OneRPCRequest,
  type OneRPCResponse,
  OneRPCSignedInClient,
  OneRPCSignedOutClient,
} from "./api/API.generated.ts";

async function http(request: OneRPCRequest, token?: string): Promise<OneRPCResponse> {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (token !== undefined) {
    headers.set("Authorization", `Bearer ${token}`);
  }
  const answer = await fetch(`https://api.example.com/${request.path}`, {
    method: request.verb,
    headers,
    body: request.body ?? null,
  });
  return { status: answer.status, body: await answer.text() };
}

export async function keep(note: Note, token: string): Promise<string> {
  const guest = new OneRPCSignedOutClient(async (request) => http(request));
  const session = new OneRPCSignedInClient(async (request) => http(request, token));
  try {
    await session.putNote({ note });
    return `${String((await guest.listNotes()).notes.length)} notes`;
  } catch (error) {
    if (error instanceof OneRPCRefused && error.status === 409) {
      return error.error.message;
    }
    throw error;
  }
}
