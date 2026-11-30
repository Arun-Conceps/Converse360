import { describe, expect, it } from "vitest";
import type { Deal, PipelineStage } from "@/types";
import { displayStageId, stageKind, terminalStageFor } from "./stage-kind";

const st = (id: string, name: string, position: number) =>
  ({ id, name, position }) as PipelineStage;
const deal = (stage_id: string, status: string) =>
  ({ id: "d", stage_id, status }) as unknown as Deal;

const stages = [
  st("new", "New Lead", 0),
  st("neg", "Negotiation", 3),
  st("won", "Won", 4),
  st("lost", "Lost", 5),
];

describe("stage-kind", () => {
  it("recognises terminal stages by name", () => {
    expect(stageKind(st("a", " WON ", 0))).toBe("won");
    expect(stageKind(st("a", "Lost", 0))).toBe("lost");
    expect(stageKind(st("a", "Negotiation", 0))).toBe("open");
  });

  it("files won/lost deals under their own column, not their stale stage", () => {
    expect(displayStageId(deal("neg", "won"), stages)).toBe("won");
    expect(displayStageId(deal("neg", "lost"), stages)).toBe("lost");
    expect(displayStageId(deal("neg", "open"), stages)).toBe("neg");
  });

  it("legacy pipeline: won falls back to the last stage, lost stays put", () => {
    const legacy = [st("a", "New", 0), st("b", "Closing", 1)];
    expect(terminalStageFor("won", legacy)?.id).toBe("b");
    expect(terminalStageFor("lost", legacy)).toBeNull();
    expect(displayStageId(deal("a", "lost"), legacy)).toBe("a");
  });
});
