// Unit tests for SEO slugging, 18+ filtering, JSON-LD escaping, robots.txt, sitemap.xml, and SSG HTML.
import assert from 'node:assert/strict';
import test from 'node:test';
import { assignDramaSlugs, pluralRu, slugifyRu, truncateMeta } from '../src/assets/js/slug.js';
import {
  buildRobotsTxt, buildSeoData, buildSitemapXml, dramaJsonLd, dramaSeoMeta,
  faqJsonLd, homeJsonLd, jsonLdScript, renderCatalogPrerender, renderDramaPrerender,
  renderHomePrerender,
} from '../seo.mjs';

test('slugifyRu: transliterates Russian titles cleanly and handles collisions deterministically', () => {
  assert.equal(slugifyRu('Одна ночь с главой компании'), 'odna-noch-s-glavoy-kompanii');
  assert.equal(slugifyRu('Фермер? На самом деле он магнат!'), 'fermer-na-samom-dele-on-magnat');
  assert.equal(slugifyRu('  — Щука и Ёж —  '), 'shchuka-i-yozh');

  const slugs = assignDramaSlugs([
    { id: 'bbbbbbbb-0000-4000-8000-000000000002', title: 'Брак по контракту', created_at: '2026-12-02T00:00:00Z' },
    { id: 'aaaaaaaa-0000-4000-8000-000000000001', title: 'Брак по контракту', created_at: '2026-12-01T00:00:00Z' },
  ]);
  assert.equal(slugs.get('aaaaaaaa-0000-4000-8000-000000000001'), 'brak-po-kontraktu');
  assert.equal(slugs.get('bbbbbbbb-0000-4000-8000-000000000002'), 'brak-po-kontraktu-bbbbbb');
});

test('pluralRu and truncateMeta format Russian metadata cleanly', () => {
  assert.equal(pluralRu(1, 'серия', 'серии', 'серий'), 'серия');
  assert.equal(pluralRu(4, 'серия', 'серии', 'серий'), 'серии');
  assert.equal(pluralRu(11, 'серия', 'серии', 'серий'), 'серий');
  assert.equal(pluralRu(21, 'серия', 'серии', 'серий'), 'серия');
  const trimmed = truncateMeta('Очень длинное описание сериала про тайную личность миллиардера и возвращение домой спустя десять лет испытаний.', 60);
  assert.ok(trimmed.length <= 60);
  assert.ok(trimmed.endsWith('…'));
});

test('buildSeoData: excludes 18+ & draft dramas, indexes only genres with >= 3 titles, escapes HTML/JSON-LD', () => {
  const catalog = {
    dramas: [
      { id: '11111111-1111-4111-8111-111111111101', title: 'Секрет </script><b>босса</b>', description: 'Описание 1', cover_url: 'https://images.dramaru.com/c1.jpg', tags: ['Романтика', 'Редкий'], play_count: 500, free_episodes: 3, age_rating: 16, is_published: true, created_at: '2026-12-01T00:00:00Z' },
      { id: '11111111-1111-4111-8111-111111111102', title: 'Второй шанс', description: 'Описание 2', cover_url: 'https://images.dramaru.com/c2.jpg', tags: ['Романтика'], play_count: 300, free_episodes: 3, age_rating: 16, is_published: true, created_at: '2026-12-02T00:00:00Z' },
      { id: '11111111-1111-4111-8111-111111111103', title: 'Тайный брак', description: 'Описание 3', cover_url: 'https://images.dramaru.com/c3.jpg', tags: ['Романтика'], play_count: 200, free_episodes: 3, age_rating: 16, is_published: true, created_at: '2026-12-03T00:00:00Z' },
      { id: '11111111-1111-4111-8111-111111111104', title: 'Взрослая драма', description: '18+ text', cover_url: 'https://images.dramaru.com/c4.jpg', tags: ['Романтика'], play_count: 999, free_episodes: 1, age_rating: 18, is_published: true, created_at: '2026-12-04T00:00:00Z' },
      { id: '11111111-1111-4111-8111-111111111105', title: 'Черновик', description: 'hidden', cover_url: 'https://images.dramaru.com/c5.jpg', tags: ['Романтика'], play_count: 999, free_episodes: 1, age_rating: 16, is_published: false, created_at: '2026-12-05T00:00:00Z' },
    ],
    episodes: [
      { drama_id: '11111111-1111-4111-8111-111111111101', episode_number: 1, duration_seconds: 90 },
      { drama_id: '11111111-1111-4111-8111-111111111101', episode_number: 2, duration_seconds: 95 },
      { drama_id: '11111111-1111-4111-8111-111111111102', episode_number: 1, duration_seconds: 80 },
    ],
    channel: {},
    genres: ['Романтика', 'Редкий'],
  };

  const seo = buildSeoData(catalog, 'https://dramaru.com');
  assert.equal(seo.dramas.length, 3, '18+ and unpublished excluded');
  assert.equal(seo.genres.length, 1, 'thin genre (<3 dramas) excluded');
  assert.equal(seo.genres[0].slug, 'romantika');
  assert.equal(seo.seoRoutes.genres['Романтика'], 'romantika');
  assert.equal(seo.seoRoutes.dramas['11111111-1111-4111-8111-111111111104'], undefined);

  // Safe HTML & JSON-LD serialization
  const d0 = seo.byId.get('11111111-1111-4111-8111-111111111101');
  const html = renderDramaPrerender(d0, seo);
  assert.ok(!html.includes('</script><b>'));
  assert.ok(html.includes('/zhanry/romantika/'));
  assert.ok(html.includes('/watch/?id=11111111-1111-4111-8111-111111111101&amp;ep=1'));

  const schemas = dramaJsonLd('https://dramaru.com', 'DramaRU', d0, seo);
  assert.equal(schemas[0]['@type'], 'TVSeries');
  assert.equal(schemas[0].numberOfEpisodes, 2);
  assert.equal(schemas[1]['@type'], 'BreadcrumbList');
  const scriptTag = jsonLdScript(schemas[0]);
  assert.ok(!scriptTag.includes('</script><b>'), 'script tag injection escaped');
  assert.ok(scriptTag.includes('\\u003c/script\\u003e'));

  const meta = dramaSeoMeta(d0);
  assert.match(meta.title, /2 серии/);

  const home = renderHomePrerender(seo);
  assert.ok(home.rows.includes('/serial/'));
  assert.ok(home.rows.includes('/zhanry/romantika/'));
  const homeSchemas = homeJsonLd('https://dramaru.com', 'DramaRU', 'support@dramaru.com', 'https://dramaru.com/assets/img/og-cover.png', seo);
  assert.equal(homeSchemas[0]['@type'], 'WebSite');
  assert.equal(homeSchemas[1]['@type'], 'Organization');

  const cat = renderCatalogPrerender(seo, { genre: seo.genres[0] });
  assert.match(cat.title, /Романтика/);
  assert.ok(cat.grid.includes('/serial/'));
  assert.ok(cat.chips.includes(`/catalog/?tag=${encodeURIComponent('Редкий')}`), 'thin genre is rendered once, without a client fetch');
});

test('robots.txt, sitemap.xml, and FAQPage JSON-LD generate valid output', () => {
  assert.equal(buildRobotsTxt({ siteUrl: 'https://dramaru.com', indexable: false }), 'User-agent: *\nDisallow: /\n');
  const robots = buildRobotsTxt({ siteUrl: 'https://dramaru.com', indexable: true });
  assert.match(robots, /User-agent: Yandex/);
  assert.match(robots, /Clean-param: ep&resume&next&sort&tag&v \//);
  assert.match(robots, /Host: https:\/\/dramaru\.com/);
  assert.match(robots, /Sitemap: https:\/\/dramaru\.com\/sitemap\.xml/);
  assert.match(robots, /Disallow: \/drama\//);

  const xml = buildSitemapXml({
    siteUrl: 'https://dramaru.com',
    staticPages: [{ slug: '', priority: '1.0' }],
    genres: [{ url: 'https://dramaru.com/zhanry/romantika/' }],
    dramas: [{ url: 'https://dramaru.com/serial/test/', publishedAt: '2026-12-07T00:00:00Z', cover: 'https://images.dramaru.com/p.jpg?a=1&b=2', title: 'A & B' }],
  });
  assert.match(xml, /xmlns:image="http:\/\/www\.google\.com\/schemas\/sitemap-image\/1\.1"/);
  assert.match(xml, /<image:loc>https:\/\/images\.dramaru\.com\/p\.jpg\?a=1&amp;b=2<\/image:loc>/);
  assert.match(xml, /<image:title>A &amp; B<\/image:title>/);

  const faq = faqJsonLd('<details><summary>Как войти?</summary><p>По <a href="/login/">почте</a>.</p></details>');
  assert.equal(faq['@type'], 'FAQPage');
  assert.equal(faq.mainEntity.length, 1);
  assert.equal(faq.mainEntity[0].name, 'Как войти?');
  assert.equal(faq.mainEntity[0].acceptedAnswer.text, 'По почте.');
});
