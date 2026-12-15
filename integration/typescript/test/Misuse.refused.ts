// What does not compile: tsc refuses a line below @ts-expect-error that does. No test runs it.
import type {
  Attachment,
  Link,
  NoteApp,
  OneRPCSignedInClient,
  OneRPCSignedOutClient,
  Photo,
} from "../src/API.generated.ts";

export function misused(signedOut: OneRPCSignedOutClient, signedIn: OneRPCSignedInClient): void {
  // @ts-expect-error: a signed-in method called on a signed-out client
  void signedOut.whoAmI();
  // @ts-expect-error: a signed-out method called on a signed-in client
  void signedIn.listShelves();
  // @ts-expect-error: one client in place of the other
  misused(signedIn, signedIn);
  // @ts-expect-error: an input without its one field
  void signedIn.dropNote({});
}

export function wrong(photo: Photo): readonly unknown[] {
  // @ts-expect-error: a known value misspelt
  const app: NoteApp = "note";
  // @ts-expect-error: one case's struct under another's name
  const attachment: Attachment = { kind: "link", value: photo };
  // @ts-expect-error: a field the schema does not have
  const link: Link = { url: "u", address: "a" };
  // @ts-expect-error: a value changed where it is held
  photo.width = 2;
  return [app, attachment, link];
}

// @ts-expect-error: a case with no answer, as one added to the schema is
export function missed(attachment: Attachment): string {
  switch (attachment.kind) {
    case "link":
      return attachment.value.url;
  }
}
