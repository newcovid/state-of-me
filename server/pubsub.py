"""Bounded in-memory asyncio.Queue pub/sub hub for SSE status streams."""
from __future__ import annotations

import asyncio
import threading
from dataclasses import dataclass

MAX_QUEUE_SIZE = 16
MAX_SUBSCRIBERS_PER_TOPIC = 64
MAX_TOTAL_CONNECTIONS = 512


class TooManyConnectionsError(Exception):
    """Raised when global or per-topic SSE subscriber limits are exceeded."""


@dataclass(eq=False)
class Subscriber:
    loop: asyncio.AbstractEventLoop
    queue: asyncio.Queue[str]
    topics: tuple[str, ...]


class PubSubHub:
    """Thread-safe pub/sub hub dispatching to per-subscriber running event loops."""

    def __init__(
        self,
        *,
        max_queue_size: int = MAX_QUEUE_SIZE,
        max_per_topic: int = MAX_SUBSCRIBERS_PER_TOPIC,
        max_total: int = MAX_TOTAL_CONNECTIONS,
    ) -> None:
        self.max_queue_size = max_queue_size
        self.max_per_topic = max_per_topic
        self.max_total = max_total
        self._lock = threading.RLock()
        self._topics: dict[str, set[Subscriber]] = {}
        self._subscribers: set[Subscriber] = set()

    @property
    def active_connections(self) -> int:
        with self._lock:
            return len(self._subscribers)

    def acquire(self, *topics: str) -> Subscriber:
        """Register a subscriber on the caller's running event loop or raise TooManyConnectionsError."""
        unique_topics = tuple(dict.fromkeys(t for t in topics if t))
        if not unique_topics:
            raise ValueError("At least one topic is required")
        loop = asyncio.get_running_loop()
        queue: asyncio.Queue[str] = asyncio.Queue(maxsize=self.max_queue_size)
        sub = Subscriber(loop=loop, queue=queue, topics=unique_topics)
        with self._lock:
            if len(self._subscribers) >= self.max_total:
                raise TooManyConnectionsError("Too many active SSE connections")
            for topic in unique_topics:
                if len(self._topics.get(topic, ())) >= self.max_per_topic:
                    raise TooManyConnectionsError("Too many active subscribers for topic")
            self._subscribers.add(sub)
            for topic in unique_topics:
                self._topics.setdefault(topic, set()).add(sub)
        return sub

    def release(self, sub: Subscriber) -> None:
        """Unregister a subscriber from all topics."""
        with self._lock:
            self._subscribers.discard(sub)
            for topic in sub.topics:
                bucket = self._topics.get(topic)
                if bucket is not None:
                    bucket.discard(sub)
                    if not bucket:
                        del self._topics[topic]

    @staticmethod
    def _enqueue(queue: asyncio.Queue[str], event_type: str) -> None:
        if queue.full():
            try:
                queue.get_nowait()
            except asyncio.QueueEmpty:
                pass
        try:
            queue.put_nowait(event_type)
        except asyncio.QueueFull:
            pass

    def publish_threadsafe(self, topic: str, event_type: str = "snapshot") -> int:
        """Publish an event to all subscribers on `topic` via their owning event loops."""
        with self._lock:
            subs = list(self._topics.get(topic, ()))
        dispatched = 0
        for sub in subs:
            try:
                if not sub.loop.is_closed():
                    sub.loop.call_soon_threadsafe(self._enqueue, sub.queue, event_type)
                    dispatched += 1
            except RuntimeError:
                pass
        return dispatched


hub = PubSubHub()
