import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  avcCodec, dramaPayload, fingerprint, groupEpisodes, humanizeTitle, inspectEpisode, seriesInfo, seriesMetaObjects,
  slugify, templatePlaylist,
} from './sync.mjs';

const P = 'drive/xiaohongshu/out/';
const old = new Date(Date.now() - 3600_000).toISOString();
const obj = (rel, etag = 'e', at = old) => ({ Key: P + rel, ETag: etag, Size: 1, LastModified: at });
const cfg = { defaultLang: 'ru', includeOriginal: true, settleMinutes: 10 };

test('humanizeTitle và slugify', () => {
  assert.equal(humanizeTitle('100_Likes_and_We_re_Over'), "100 Likes and We're Over");
  assert.equal(humanizeTitle('3000_Loyal_Men_Saved_My_Factory'), '3000 Loyal Men Saved My Factory');
  assert.equal(humanizeTitle('Dad_s_Secret'), "Dad's Secret");
  assert.equal(slugify('100_Likes_and_We_re_Over'), '100-likes-and-we-re-over');
  assert.match(slugify('Тайна'), /^[0-9a-f]{12}$/);
});

test('groupEpisodes chỉ nhận thư mục tập là số', () => {
  const eps = groupEpisodes([
    obj('A/01/video.mp4'), obj('A/01/ru/voice.wav'), obj('A/notes/x.txt'), obj('A/00/video.mp4'), obj('B.txt'),
  ], P);
  assert.deepEqual([...eps.keys()], ['A/01']);
  assert.equal(eps.get('A/01').number, 1);
  assert.ok(eps.get('A/01').files.has('ru/voice.wav'));
});

test('inspectEpisode: đủ file, thứ tự ngôn ngữ, chờ ổn định', () => {
  const files = ['video.mp4', 'background.wav', 'original/voice.wav', 'en/voice.wav', 'ru/voice.wav', 'ru/sub.srt'];
  const ep = groupEpisodes(files.map((f) => obj(`A/01/${f}`)), P).get('A/01');
  assert.deepEqual(inspectEpisode(ep, cfg), { ready: true, langs: ['ru', 'en', 'original'] });
  assert.deepEqual(inspectEpisode(ep, { ...cfg, includeOriginal: false }).langs, ['ru', 'en']);

  const onlyOriginal = groupEpisodes(['video.mp4', 'background.wav', 'original/voice.wav'].map((f) => obj(`A/01/${f}`)), P).get('A/01');
  assert.equal(inspectEpisode(onlyOriginal, cfg).ready, false);

  const fresh = groupEpisodes([obj('A/01/video.mp4'), obj('A/01/background.wav'),
    obj('A/01/ru/voice.wav', 'e', new Date().toISOString())], P).get('A/01');
  assert.equal(inspectEpisode(fresh, cfg).ready, false);
});

test('fingerprint đổi khi file dùng để đóng gói đổi, không đổi theo metadata.json', () => {
  const mk = (voiceTag, metaTag) => groupEpisodes([obj('A/01/video.mp4'), obj('A/01/background.wav'),
    obj('A/01/ru/voice.wav', voiceTag), obj('A/01/metadata.json', metaTag)], P).get('A/01');
  assert.equal(fingerprint(mk('v1', 'm1'), ['ru']), fingerprint(mk('v1', 'm2'), ['ru']));
  assert.notEqual(fingerprint(mk('v1', 'm1'), ['ru']), fingerprint(mk('v2', 'm1'), ['ru']));
});

test('templatePlaylist thay tên file và tính băng thông đỉnh', () => {
  const text = '#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-MAP:URI="video.mp4",BYTERANGE="868@0"\n'
    + '#EXTINF:8.000000,\n#EXT-X-BYTERANGE:2000000@868\nvideo.mp4\n'
    + '#EXTINF:4.000000,\n#EXT-X-BYTERANGE:500000@2000868\nvideo.mp4\n#EXT-X-ENDLIST\n';
  const r = templatePlaylist(text, 'video.mp4');
  assert.equal(r.bandwidth, 2000000);
  assert.ok(r.playlist.includes('#EXT-X-MAP:URI="{{URI}}",BYTERANGE="868@0"'));
  assert.equal(r.playlist.split('\n').filter((l) => l === '{{URI}}').length, 2);
  assert.ok(!r.playlist.includes('video.mp4'));
  assert.throws(() => templatePlaylist(text, 'other.mp4'));
});

test('avcCodec và seriesInfo', () => {
  assert.equal(avcCodec('High', 31), 'avc1.64001f');
  assert.equal(avcCodec('Main', 40), 'avc1.4d4028');
  assert.equal(avcCodec('Constrained Baseline', 30), 'avc1.42e01e');
  assert.deepEqual(seriesInfo({ title_ru: null, genre: null }), { title: null, tags: [] });
  assert.deepEqual(seriesInfo({ title_ru: ' Тайна ', genre: 'драма, месть' }), { title: 'Тайна', tags: ['драма', 'месть'] });
  assert.deepEqual(seriesInfo(null), { title: null, tags: [] });
});

test('seriesMetaObjects chỉ nhận metadata.json cấp phim', () => {
  const m = seriesMetaObjects([obj('A/metadata.json'), obj('A/01/metadata.json'), obj('B/notes.json'),
    { ...obj('C/metadata.json'), Size: 0 }], P);
  assert.deepEqual([...m.keys()], ['A']);
});

test('dramaPayload lấy tên, mô tả, thể loại tiếng Nga, poster và trạng thái', () => {
  const p = dramaPayload({
    series: 'X',
    raw: {
      title: 'Ten Years', title_ru: ' Десять лет ', description_ru: 'Описание', genres: ['Female'],
      genres_ru: ['Для женщин', ' Дворец ', 'Дворец', ''], cover: 'https://cdn.example.test/p.jpg',
      status: 'rejected_subs', source: 'stardust', book_id: '1', is_ai: true, total_episodes: 30,
    },
  });
  assert.equal(p.title, 'Десять лет');
  assert.equal(p.description, 'Описание');
  assert.deepEqual(p.tags, ['Для женщин', 'Дворец']);
  assert.equal(p.cover_src, 'https://cdn.example.test/p.jpg');
  assert.equal(p.status, 'rejected_subs');
  assert.equal(p.meta.book_id, '1');
  assert.equal(p.meta.total_episodes, 30);
  // http:// và trường thiếu: bỏ qua, không làm hỏng dữ liệu cũ
  const q = dramaPayload({ raw: { cover: 'http://x.test/p.jpg', title_ru: '' } });
  assert.equal(q.cover_src, null);
  assert.equal(q.title, null);
  assert.deepEqual(q.tags, []);
});
