-- Comments are no longer part of the app. Remove both RPC entry points and
-- direct API access, including for older clients. Keep historical rows and
-- episode counters intact; removing the feature does not purge user data.

drop function if exists public.get_video_comments(uuid);
drop function if exists public.add_comment(uuid, text);

revoke all privileges on table public.comments from public, anon, authenticated;
drop policy if exists "bình luận ai cũng đọc được" on public.comments;

notify pgrst, 'reload schema';
