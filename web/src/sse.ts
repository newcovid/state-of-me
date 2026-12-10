export interface SseFallbackOptions<T> {
  streamUrl: string;
  pollFn: (signal: AbortSignal) => Promise<T>;
  onSnapshot: (data: T, transport: "sse" | "poll") => void;
  onUnavailable?: () => void;
  onError?: (error: Error) => void;
  onTransportChange?: (transport: "sse" | "poll") => void;
  pollIntervalMs?: number;
  errorWindowMs?: number;
  maxErrorsInWindow?: number;
  reconnectDelaysMs?: [number, number];
}

export class SsePollingClient<T> {
  private readonly options: SseFallbackOptions<T>;
  private readonly pollIntervalMs: number;
  private readonly errorWindowMs: number;
  private readonly maxErrorsInWindow: number;
  private readonly reconnectDelaysMs: [number, number];

  private es: EventSource | null = null;
  private pollTimer: ReturnType<typeof setInterval> | null = null;
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  private inflight: AbortController | null = null;
  private generation = 0;
  private closed = false;
  private hasReceivedSseSnapshot = false;
  private reconnectAttempt = 0;
  private errorTimestamps: number[] = [];
  private transport: "sse" | "poll" = "sse";

  constructor(options: SseFallbackOptions<T>) {
    this.options = options;
    this.pollIntervalMs = options.pollIntervalMs ?? 5000;
    this.errorWindowMs = options.errorWindowMs ?? 15000;
    this.maxErrorsInWindow = options.maxErrorsInWindow ?? 3;
    this.reconnectDelaysMs = options.reconnectDelaysMs ?? [30000, 60000];
  }

  start(): void {
    if (this.closed) return;
    if (typeof EventSource === "undefined") {
      this.enterPollingFallback(true);
      return;
    }
    this.openSse();
  }

  stop(): void {
    this.closed = true;
    this.generation++;
    this.closeSse();
    this.stopPolling();
    if (this.reconnectTimer !== null) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    this.inflight?.abort();
    this.inflight = null;
  }

  refreshNow(): void {
    if (this.closed) return;
    if (this.transport === "poll" || !this.es || this.es.readyState !== 1) {
      void this.runPoll();
    }
  }

  getTransport(): "sse" | "poll" {
    return this.transport;
  }

  private openSse(): void {
    if (this.closed || typeof EventSource === "undefined") return;
    this.closeSse();
    if (this.reconnectTimer !== null) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }

    const ownGeneration = this.generation;
    let source: EventSource;
    try {
      source = new EventSource(this.options.streamUrl);
    } catch {
      this.enterPollingFallback(true);
      return;
    }

    this.es = source;
    this.hasReceivedSseSnapshot = false;

    const handleSnapshot = (raw: string) => {
      if (this.closed || ownGeneration !== this.generation) return;
      try {
        const parsed = JSON.parse(raw) as T;
        this.hasReceivedSseSnapshot = true;
        this.errorTimestamps = [];
        this.reconnectAttempt = 0;
        if (this.transport !== "sse") {
          this.transport = "sse";
          this.stopPolling();
          this.options.onTransportChange?.("sse");
        }
        this.options.onSnapshot(parsed, "sse");
      } catch (err) {
        this.options.onError?.(err instanceof Error ? err : new Error("Invalid SSE snapshot"));
      }
    };

    source.addEventListener("snapshot", (event: Event) => {
      const data = (event as MessageEvent<string>).data;
      if (typeof data === "string") {
        handleSnapshot(data);
      }
    });

    source.addEventListener("message", (event: Event) => {
      const data = (event as MessageEvent<string>).data;
      if (typeof data === "string" && data.trim().startsWith("{")) {
        handleSnapshot(data);
      }
    });

    source.addEventListener("unavailable", () => {
      if (this.closed || ownGeneration !== this.generation) return;
      this.options.onUnavailable?.();
    });

    source.onerror = () => {
      if (this.closed || ownGeneration !== this.generation) return;
      const now = Date.now();
      this.errorTimestamps = this.errorTimestamps.filter((ts) => now - ts <= this.errorWindowMs);
      this.errorTimestamps.push(now);

      const isClosed = typeof EventSource !== "undefined" && source.readyState === 2;
      const tooManyErrors = this.errorTimestamps.length > this.maxErrorsInWindow;
      const initialFailure = !this.hasReceivedSseSnapshot;

      if (isClosed || tooManyErrors || initialFailure) {
        this.enterPollingFallback(true);
      }
    };
  }

  private enterPollingFallback(scheduleReconnect: boolean): void {
    this.closeSse();
    if (this.transport !== "poll") {
      this.transport = "poll";
      this.options.onTransportChange?.("poll");
    }
    if (this.pollTimer === null) {
      void this.runPoll();
      this.pollTimer = setInterval(() => {
        void this.runPoll();
      }, this.pollIntervalMs);
    }
    if (scheduleReconnect && this.reconnectTimer === null && typeof EventSource !== "undefined") {
      const delay =
        this.reconnectAttempt === 0 ? this.reconnectDelaysMs[0] : this.reconnectDelaysMs[1];
      this.reconnectAttempt++;
      this.reconnectTimer = setTimeout(() => {
        this.reconnectTimer = null;
        if (!this.closed) {
          this.openSse();
        }
      }, delay);
    }
  }

  private closeSse(): void {
    if (this.es) {
      try {
        this.es.close();
      } catch {
        // Ignore close errors.
      }
      this.es = null;
    }
  }

  private stopPolling(): void {
    if (this.pollTimer !== null) {
      clearInterval(this.pollTimer);
      this.pollTimer = null;
    }
  }

  private async runPoll(): Promise<void> {
    if (this.closed || this.inflight) return;
    const ownGeneration = this.generation;
    const controller = new AbortController();
    this.inflight = controller;
    const timeout = setTimeout(() => controller.abort(), 8000);
    try {
      const data = await this.options.pollFn(controller.signal);
      if (this.closed || ownGeneration !== this.generation) return;
      this.options.onSnapshot(data, "poll");
    } catch (err) {
      if (this.closed || ownGeneration !== this.generation) return;
      this.options.onError?.(err instanceof Error ? err : new Error("Polling failed"));
    } finally {
      clearTimeout(timeout);
      if (this.inflight === controller) {
        this.inflight = null;
      }
    }
  }
}
