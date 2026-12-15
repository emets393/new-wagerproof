// Hear the Call audio: served from the site, public/play/calls/{bleeped,clean}/NN.mp3 (copied from the clip
// pipeline's output). Bleeped plays during the question, clean at the reveal.
export type CallKind = "bleeped" | "clean";

export const callUrl = (kind: CallKind, id: string) => `/play/calls/${kind}/${id}.mp3`;
