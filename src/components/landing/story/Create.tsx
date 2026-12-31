import { useLayoutEffect, useRef, useState } from "react";
import { mountAgentDemo } from "./agentDemo";
import template from "./AgentDemo.html?raw";
import hawk from "./LineHawk.svg?raw";
import styles from "./Create.css?inline";

const stages = [
  [
    "Set your",
    "agent’s rules.",
    "Choose how much risk to take and which games to skip.",
  ],
  [
    "Checking",
    "the lines.",
    "Line Hawk scans more lines than you could ever check by hand.",
  ],
  [
    "See your",
    "agent’s picks.",
    "Check the odds and the numbers behind each pick.",
  ],
];

export default function Create({ paused }: { paused: boolean }) {
  const host = useRef<HTMLDivElement>(null);
  const demo = useRef<ReturnType<typeof mountAgentDemo> | null>(null);
  const [{ active, previous }, change] = useState({ active: 0, previous: 0 });

  useLayoutEffect(() => {
    const node = host.current!;
    // Keep the app controls and their SVG fragments isolated from the page's CSS.
    const root = node.shadowRoot ?? node.attachShadow({ mode: "open" });
    const sheet = document.createElement("style");
    sheet.textContent = styles;
    const fragment = document.createElement("template");
    fragment.innerHTML = template;
    fragment.content.querySelector(".actor")!.innerHTML = hawk;
    root.replaceChildren(sheet, fragment.content);
    const instance = mountAgentDemo(root, (next) =>
      change(({ active }) => ({ active: next, previous: active })),
    );
    demo.current = instance;
    return () => {
      instance.destroy();
      demo.current = null;
      root.replaceChildren();
    };
  }, []);

  useLayoutEffect(() => {
    demo.current?.setPaused(paused);
  }, [paused]);

  return (
    <section id="create" className="tour-creation" aria-label="Create an agent">
      <h2
        className="tour-chapters"
        aria-label={stages[active].slice(0, 2).join(" ")}
      >
        {stages.map(([lead, rest], index) => (
          <button
            type="button"
            key={lead}
            aria-pressed={active === index}
            data-wrap={
              active !== previous && index !== previous && index !== active
            }
            data-slot={["center", "right", "left"][(index - active + 3) % 3]}
            onClick={() => demo.current?.seek(index)}
          >
            {lead} <span>{rest}</span>
          </button>
        ))}
      </h2>
      <div className="tour-chapter-copy">
        {stages.map(([, , copy], index) => (
          <p key={copy} aria-hidden={index !== active}>
            {copy}
          </p>
        ))}
      </div>
      <div ref={host} />
    </section>
  );
}
