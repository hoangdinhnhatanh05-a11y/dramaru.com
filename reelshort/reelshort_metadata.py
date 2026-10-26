#!/usr/bin/env python3
"""Thu thập metadata công khai (tên phim, số tập, link trang từng tập) từ ReelShort.

Cách dùng:
    python3 reelshort_metadata.py <link-trang-full-episodes> [file-csv-ra]

Ví dụ:
    python3 reelshort_metadata.py \
        "https://www.reelshort.com/vi/full-episodes/b%C3%AA-b%E1%BB%91i-gi%E1%BB%9Bi-th%C6%B0%E1%BB%A3ng-l%C6%B0u-69c0ab78d296a7b360083379" \
        reelshort_bebeoi.csv

Nguồn dữ liệu: HTML công khai + JSON-LD (schema.org VideoObject) có sẵn trên từng
trang. Chỉ lấy metadata; trường contentUrl (link stream m3u8) được loại bỏ có chủ
đích vì nội dung video thuộc bản quyền ReelShort. Nghỉ 1 giây giữa các request.
"""

import csv
import datetime
import html
import json
import re
import sys
import time
import urllib.request

BASE = "https://www.reelshort.com"
HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
        "(KHTML, like Gecko) Chrome/126.0 Safari/537.36"
    ),
    "Accept-Language": "vi,en;q=0.8",
}
MAX_PAGES = 50


def fetch(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read().decode("utf-8", errors="replace")


def jsonld_video(page):
    """Trả về dict VideoObject đầu tiên trong JSON-LD của trang (nếu có)."""
    m = re.search(r'<script type="application/ld\+json">(.*?)</script>', page, re.S)
    if not m:
        return {}
    try:
        data = json.loads(m.group(1))
    except json.JSONDecodeError:
        return {}
    graph = data.get("@graph", []) if isinstance(data, dict) else data
    for it in graph:
        if isinstance(it, dict) and it.get("@type") == "VideoObject":
            return it
    return {}


def iso_duration_to_minutes(value):
    """PT2M29S -> '2:29'."""
    m = re.match(r"PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?", value or "")
    if not m:
        return ""
    h, mi, s = (int(x) if x else 0 for x in m.groups())
    return f"{h * 60 + mi}:{s:02d}" if not h else f"{h}:{mi:02d}:{s:02d}"


def meta_content(page, name):
    m = re.search(
        r'<meta[^>]+(?:property|name)=["\']%s["\'][^>]+content=["\']([^"\']*)' % re.escape(name),
        page,
        re.I,
    ) or re.search(
        r'<meta[^>]+content=["\']([^"\']*)["\'][^>]+(?:property|name)=["\']%s["\']' % re.escape(name),
        page,
        re.I,
    )
    return html.unescape(m.group(1)).strip() if m else ""


def show_id_from_url(url):
    m = re.search(r"-([0-9a-f]{24})(?:/\d+)?/?$", url.rstrip("/"))
    return m.group(1) if m else ""


def episode_links(page, show_id):
    out = {}
    for href, text in re.findall(r'<a[^>]+href="([^"]+)"[^>]*>(.*?)</a>', page, re.S | re.I):
        if "/episodes/" not in href or show_id not in href:
            continue
        clean = html.unescape(re.sub(r"<[^>]+>", "", text)).strip()
        out[href] = clean
    return out


def episode_info(href, anchor_text):
    slug = href.rstrip("/").rsplit("/", 1)[-1]
    if slug.startswith("trailer-"):
        return 0, "Trailer", "Trailer"
    m = re.match(r"episode-(\d+)-", slug)
    if m:
        n = int(m.group(1))
        return n, f"Tập {n}", "Tập"
    return -1, anchor_text or slug, "Khác"


def collect(show_url):
    show_id = show_id_from_url(show_url)
    if not show_id:
        sys.exit("Không tìm thấy mã bộ phim (24 ký tự) trong link. Kiểm tra lại URL.")

    links, show_title, description = {}, "", ""
    for page_no in range(1, MAX_PAGES + 1):
        url = show_url.rstrip("/") if page_no == 1 else f"{show_url.rstrip('/')}/{page_no}"
        try:
            page = fetch(url)
        except urllib.error.HTTPError as e:
            print(f"  Trang {page_no}: HTTP {e.code} — dừng phân trang.")
            break
        if not show_title:
            show_title = meta_content(page, "og:title") or re.search(
                r"<title>([^<]*)</title>", page
            ).group(1).split("|")[0].strip()
            show_title = re.sub(
                r"\s*(Toàn bộ các tập|Full Episodes|All Episodes)\s*$", "", show_title
            ).strip()
            description = meta_content(page, "og:description") or meta_content(page, "description")
        found = episode_links(page, show_id)
        new = {k: v for k, v in found.items() if k not in links}
        links.update(found)
        print(f"  Trang {page_no}: {len(new)} tập mới (tổng {len(links)})")
        if not new:
            break
        time.sleep(1)
    return show_id, show_title, description, links


def collect_details(url):
    """Đọc trang từng tập để lấy VideoObject: tên, thời lượng, lượt xem...

    Chỉ giữ metadata công khai; contentUrl (stream) bị loại.
    """
    try:
        page = fetch(url)
    except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError) as e:
        print(f"    ! Không đọc được chi tiết ({e})")
        return {}
    vo = jsonld_video(page)
    stat = vo.get("interactionStatistic", {}) or {}
    return {
        "ten_goc": vo.get("name", ""),
        "thoi_luong": iso_duration_to_minutes(vo.get("duration", "")),
        "luot_xem": stat.get("userInteractionCount", "") if isinstance(stat, dict) else "",
        "ngay_dang": (vo.get("uploadDate", "") or "")[:10],
        "anh_thumbnail": vo.get("thumbnailUrl", ""),
        "link_embed": vo.get("embedUrl", ""),
        "mo_ta": vo.get("description", ""),
    }


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    show_url = sys.argv[1]
    out_path = sys.argv[2] if len(sys.argv) > 2 else "reelshort_episodes.csv"

    print(f"Thu thập: {show_url}")
    show_id, title, desc, links = collect(show_url)
    if not links:
        sys.exit("Không tìm thấy link tập nào — trang có thể render bằng JS.")

    rows = []
    for i, (href, text) in enumerate(links.items(), 1):
        num, name, kind = episode_info(href, text)
        full_url = href if href.startswith("http") else BASE + href
        print(f"  Chi tiết {i}/{len(links)}: {name}")
        d = collect_details(full_url)
        rows.append(
            {
                "so_tap": num,
                "ten": name,
                "ten_goc": d.get("ten_goc", ""),
                "thoi_luong": d.get("thoi_luong", ""),
                "luot_xem": d.get("luot_xem", ""),
                "ngay_dang": d.get("ngay_dang", ""),
                "anh_thumbnail": d.get("anh_thumbnail", ""),
                "bo_phim": title,
                "link_bo": show_url.rstrip("/"),
                "link": full_url,
                "link_embed": d.get("link_embed", ""),
                "loai": kind,
                "ma_bo": show_id,
                "mo_ta": d.get("mo_ta", "") or desc,
                "ngay_thu_thap": datetime.date.today().isoformat(),
            }
        )
        time.sleep(1)
    rows.sort(key=lambda r: r["so_tap"])

    with open(out_path, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()), delimiter="|")
        w.writeheader()
        w.writerows(rows)

    print(f"\nXong: {len(rows)} dòng -> {out_path}")
    print(f"Bộ phim: {title} (mã {show_id})")


if __name__ == "__main__":
    main()
