"use client";

import { useEffect, useState } from "react";

// Build 24 (10 Dec): Notices from organisations a signed-in person Belongs with, shown on Home.
// Notices only (template_style notice_board), never letters. Mirrors the iOS Home feed (HomeNoticesSection.swift).
// The website has no block list yet, so there is nothing to exclude; Leaving removes the follow, so those notices drop out.

export type HomeNoticeRow = {
  id: string;
  business_profile_id: string;
  title: string;
  summary: string | null;
  body: string | null;
  template_style: string;
  status: string;
  published_at: string | null;
  created_at: string;
};

const SELECT = "id,business_profile_id,title,summary,body,template_style,status,published_at,created_at";

/** The rules, in one place: still Belonging, published, a Notice (not a letter), newest first. */
export function pickHomeNotices(followedIDs: string[], rows: HomeNoticeRow[], limit = 5): HomeNoticeRow[] {
  const belongs = new Set(followedIDs);
  return rows
    .filter((row) => belongs.has(row.business_profile_id) && row.status === "published" && row.template_style === "notice_board")
    .sort((a, b) => new Date(b.published_at ?? b.created_at).getTime() - new Date(a.published_at ?? a.created_at).getTime())
    .slice(0, limit);
}

export default function HomeNotices({
  followedIDs,
  hostNames,
  rest,
  token,
}: {
  followedIDs: string[];
  hostNames: Map<string, string>;
  rest: <T>(path: string, options?: RequestInit, accessToken?: string) => Promise<T>;
  token?: string;
}) {
  const [rows, setRows] = useState<HomeNoticeRow[]>([]);
  const [openID, setOpenID] = useState<string | null>(null);
  const key = followedIDs.join(",");

  useEffect(() => {
    let cancelled = false;
    if (!key) {
      setRows([]);
      return;
    }
    rest<HomeNoticeRow[]>(
      `member_notices?select=${SELECT}&business_profile_id=in.(${key})&status=eq.published&template_style=eq.notice_board&order=published_at.desc.nullslast,created_at.desc&limit=30`,
      {},
      token,
    )
      .then((loaded) => { if (!cancelled) setRows(loaded ?? []); })
      .catch(() => { if (!cancelled) setRows([]); });
    return () => { cancelled = true; };
  }, [key, rest, token]);

  if (!followedIDs.length) return null;
  const items = pickHomeNotices(followedIDs, rows);

  return (
    <div className="home-notices" aria-label="Notices from organisations you Belong with" style={{ marginTop: 14 }}>
      <h3 style={{ color: "#fff", textShadow: "0 1px 8px rgba(0,0,0,0.45)", margin: "0 0 8px" }}>Notices from organisations you Belong with</h3>
      {items.map((row) => {
        const isOpen = openID === row.id;
        const name = hostNames.get(row.business_profile_id) ?? "An organisation you Belong with";
        return (
          <article key={row.id} className="notice-card pcc-card" style={{ marginBottom: 10 }}>
            <button
              type="button"
              className="notice-card__head"
              aria-expanded={isOpen}
              aria-label={`Notice from ${name}: ${row.title}`}
              onClick={() => setOpenID(isOpen ? null : row.id)}
            >
              <span>
                <span className="area-pill" style={{ background: "var(--orange, #e8590c)", color: "#fff", borderColor: "transparent", fontWeight: 800, letterSpacing: "0.06em", marginRight: 8 }}>NOTICE</span>
                <strong>{name}</strong>
                <br />
                <strong>{row.title}</strong>
                <em>{new Date(row.published_at ?? row.created_at).toLocaleDateString()}</em>
              </span>
            </button>
            {row.summary && !isOpen ? <p>{row.summary}</p> : null}
            {isOpen ? (
              <div className="notice-card__body notice-detail">
                {row.summary ? <p className="notice-detail__summary">{row.summary}</p> : null}
                {row.body ? row.body.split(/\n{2,}/).map((para, index) => <p key={index}>{para}</p>) : null}
              </div>
            ) : null}
          </article>
        );
      })}
      <p className="panel-note" style={{ color: "#fff", textShadow: "0 1px 6px rgba(0,0,0,0.45)" }}>
        {items.length
          ? "You can also find an organisation's Notices on its page, under Notices."
          : "No new Notices right now. When an organisation you Belong with posts one, it shows here. You can also find Notices on the organisation's page, under Notices."}
      </p>
    </div>
  );
}
