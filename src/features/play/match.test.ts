import { test, expect } from "vitest";
import { matchScore } from "./match";
const s = (q: string, name: string) => matchScore(q.split(" "), name);
test("fuzzy", () => {
  expect(s("navare", "john navarre")).toBeGreaterThan(0);
  expect(s("pepoles", "donovan peoples jones")).toBeGreaterThan(0);
  expect(s("biakabutka", "tshimanga biakabutuka")).toBeGreaterThan(0);
  expect(s("mcarthy", "jj mccarthy")).toBeGreaterThan(0);
  expect(s("henne", "chad henne")).toBe(3);
  expect(s("zzz", "chad henne")).toBe(0);
  expect(s("chad", "john navarre")).toBe(0);
  expect(s("woodsen", "charles woodson")).toBeGreaterThan(s("woodsen", "lamarr woodley"));
});
