-- saved_videos: user's saved YouTube workout videos shown on Home screen
CREATE TABLE IF NOT EXISTS saved_videos (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  youtube_video_id TEXT NOT NULL,
  title            TEXT NOT NULL,
  thumbnail_url    TEXT NOT NULL,
  added_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE saved_videos ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can manage own videos"
  ON saved_videos FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

CREATE INDEX saved_videos_user_id_added_at ON saved_videos (user_id, added_at DESC);
