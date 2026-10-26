// ignore_for_file: constant_identifier_names
// Supabase RPC functions, see backend/supabase/migrations

// home page tabs (Популярное · Новинки · Топ · genres) and the "Рекомендации" feed
const GET_DRAMA_CATALOG = 'get_drama_catalog';
const GET_DRAMA_GENRES = 'get_drama_genres';
const GET_DRAMA_FEED = 'get_drama_feed';

// episodes of one drama, with the lock state for the current viewer
const GET_DRAMA_LIST = 'get_drama_list';
// the seasons of one franchise (DramaMeta.seasonGroup), by season number
const GET_DRAMA_SEASONS = 'get_drama_seasons';
const GET_UNLOCK_QUOTE = 'get_unlock_quote';
const UNLOCK_EPISODES = 'unlock_episodes';

const GET_VIDEO_COMMENT = 'get_video_comments';
const ADD_COMMENT = 'add_comment';
const RECORD_PLAY = 'record_play';

const GET_MY_WALLET = 'get_my_wallet';
