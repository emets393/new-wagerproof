import Create from "./story/Create";
import Feed from "./story/Feed";
import Leaderboard from "./story/Leaderboard";
import Parlay from "./story/Parlay";

export default function AgentStory({ paused }: { paused: boolean }) {
  return (
    <>
      <Create paused={paused} />
      <Feed paused={paused} />
      <Leaderboard paused={paused} />
      <Parlay paused={paused} />
    </>
  );
}
