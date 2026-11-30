import { describe, expect, it } from "vitest";
import { parseSetupVideo, setupVideoFor } from "./setup-video";

describe("setup video", () => {
  it("rebuilds the frame URL from a parsed id", () => {
    expect(parseSetupVideo("https://youtu.be/dQw4w9WgXcQ")).toEqual({
      kind: "iframe",
      src: "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
    });
    expect(parseSetupVideo("https://vimeo.com/123456")?.kind).toBe("iframe");
  });

  it("refuses non-https, unknown hosts and junk", () => {
    expect(parseSetupVideo("http://youtu.be/dQw4w9WgXcQ")).toBeNull();
    expect(parseSetupVideo("https://evil.test/embed/x")).toBeNull();
    expect(parseSetupVideo("not a url")).toBeNull();
    expect(parseSetupVideo(undefined)).toBeNull();
  });

  it("falls back to default and tolerates bad JSON", () => {
    const map = JSON.stringify({ default: "https://youtu.be/dQw4w9WgXcQ" });
    expect(setupVideoFor("contacts", map)?.kind).toBe("iframe");
    expect(setupVideoFor("contacts", "{oops")).toBeNull();
    expect(setupVideoFor("contacts", undefined)).toBeNull();
  });
});
