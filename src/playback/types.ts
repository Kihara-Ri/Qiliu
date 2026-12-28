export type PlaybackPhase =
  | "idle"
  | "resolving"
  | "connecting"
  | "playing"
  | "replay"
  | "paused"
  | "recovering"
  | "offline"
  | "error";

export interface PlaybackViewState {
  phase: PlaybackPhase;
  headline: string;
  detail: string;
  mutedByPolicy: boolean;
  /** The source can never play here, so trying again is not offered. */
  blocked?: boolean;
}

export interface PlaybackStats {
  connecting: boolean;
  active: boolean;
  live: boolean;
  replay: boolean;
  platform: string;
  platformLabel: string;
  sourceUrl: string;
  roomId: string;
  anchor: string;
  title: string;
  avatarUrl: string;
  coverUrl: string;
  qualityLabel: string;
  selectedQualityValue: number;
  qualityOptions: StreamQualityOption[];
  nominalBitrateKbps: number;
  measuredBitrateKbps: number | null;
  resolution: string;
  frameRate: number | null;
  bufferedSeconds: number | null;
  droppedFrames: number | null;
  totalFrames: number | null;
  lineLabel: string;
  selectedLineIndex: number;
  lineOptions: StreamLineOption[];
  connectionHealth: string;
}

export interface StreamQualityOption {
  value: number;
  label: string;
}

export interface StreamLineOption {
  index: number;
  label: string;
}

export interface LiveStream {
  iptvSessionId?: number;
  platform: string;
  platformLabel: string;
  sourceUrl: string;
  roomId: string;
  title: string;
  anchor: string;
  avatarUrl: string;
  coverUrl: string;
  isLive: boolean;
  isReplay: boolean;
  url: string | null;
  lineIndex: number;
  lineCount: number;
  lineName: string;
  lineOptions: StreamLineOption[];
  qualityLabel: string;
  qualityOptions: StreamQualityOption[];
  bitrate: number;
  startPositionSeconds: number;
  format: string;
}
