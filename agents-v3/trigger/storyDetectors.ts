// storyDetectors — refreshes the owner's Edge Stories candidate queue.
//
// Every 30 minutes through the US betting day. Frequent because several
// triggers only exist late: the NBA prop board and referee assignments land
// mid-morning, injury news breaks all afternoon, and splits move until tip.
// Each run is a full re-detection; the ingest is idempotent, so a candidate is
// created once and then only gains or loses subjects.
//
// No LLM call and no push here, so this does not touch the daily spend cap.
// See .claude/docs/36_edge_stories.md.

import { schedules, logger } from "@trigger.dev/sdk";
import { runStoryDetectors } from "../src/stories/runDetectors";

export const storyDetectors = schedules.task({
  id: "story-detectors",
  cron: { pattern: "*/30 8-23 * * *", timezone: "America/New_York" },
  maxDuration: 300,
  run: async () => {
    const result = await runStoryDetectors();

    logger.info("story detectors complete", {
      detections: result.detections,
      bySituation: result.bySituation,
      ingest: result.ingest,
    });

    // A failed detector is silent to the owner — its story type just stops
    // appearing — so make it loud here.
    if (result.failed.length > 0) {
      logger.error("story detectors failed", { failed: result.failed });
    }

    return result;
  },
});
