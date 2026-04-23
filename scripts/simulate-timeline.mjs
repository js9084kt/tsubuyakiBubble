// 各ユーザー視点でタイムラインに出るべきバブルをシミュレート。
// アプリの prioritizedDocsByPreferredLanguage + candidateBubble + refill を再現。

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import admin from "firebase-admin";

const __dirname = dirname(fileURLToPath(import.meta.url));
admin.initializeApp({
  credential: admin.credential.cert(
    JSON.parse(readFileSync(resolve(__dirname, "service-account.json"), "utf8"))
  ),
});

const db = admin.firestore();

// アプリ側と同じ値
const MAX_BUBBLE_COUNT = 7;
const MAX_PER_AUTHOR = 3;
const TAP_COUNT = 25; // 25 回タップ分をシミュレート

async function main() {
  // 1. Firestore クエリと同等: isPrivate=false + timestamp DESC + limit 100
  const snap = await db
    .collection("bubbles")
    .where("isPrivate", "==", false)
    .orderBy("timestamp", "desc")
    .limit(100)
    .get();

  const pool = snap.docs.map((d) => ({
    docId: d.id,
    userId: d.data().userId,
    message: (d.data().message ?? "").slice(0, 15),
    ts: d.data().timestamp?.toMillis() ?? 0,
  }));
  console.log(`pool サイズ: ${pool.length} (isPrivate=false のみ)\n`);

  // 2. bubble を持つ全 userId
  const bubbleUserIds = [...new Set(pool.map((b) => b.userId))];
  console.log(`bubble 投稿者 ${bubbleUserIds.length} 人: ${bubbleUserIds.join(", ")}\n`);

  // 3. 各ユーザー視点でシミュレート
  for (const myUID of bubbleUserIds) {
    const othersPool = pool.filter((b) => b.userId !== myUID);
    console.log(`\n======== 視点: ${myUID} (自分以外 ${othersPool.length} 件) ========\n`);

    // bootstrap: 6 件
    const seen = new Set();
    const display = [];

    function pickOne(excluding) {
      // 未読 > 既読 の優先順位
      const unseen = othersPool.filter((b) => !seen.has(b.docId));
      const seenList = othersPool.filter((b) => seen.has(b.docId));
      const ordered = [...unseen, ...seenList]; // unseen が前
      for (const b of ordered) {
        if (excluding.has(b.docId)) continue;
        const sameAuthor = display.filter((d) => d.userId === b.userId).length;
        if (sameAuthor >= MAX_PER_AUTHOR) continue;
        return b;
      }
      return null;
    }

    // bootstrap
    const bootstrapExcluding = new Set();
    for (let i = 0; i < MAX_BUBBLE_COUNT - 1; i++) {
      const picked = pickOne(bootstrapExcluding);
      if (!picked) break;
      display.push(picked);
      bootstrapExcluding.add(picked.docId);
    }
    console.log(`bootstrap 結果 (${display.length} 件):`);
    for (const b of display) {
      console.log(`  ${b.userId.slice(0, 12)}…  ${JSON.stringify(b.message)}`);
    }

    // タップシミュレート
    const popped = [];
    for (let tap = 0; tap < TAP_COUNT; tap++) {
      if (display.length === 0) break;
      // 先頭をタップする想定
      const poppedB = display.shift();
      seen.add(poppedB.docId);
      popped.push(poppedB);

      // refill
      const excluding = new Set(display.map((d) => d.docId));
      excluding.add(poppedB.docId); // lastPopped
      const next = pickOne(excluding);
      if (next) display.push(next);
    }

    const uniqueShown = new Set(popped.map((p) => p.docId)).size;
    console.log(`\n${TAP_COUNT} 回タップ後、ユニーク表示: ${uniqueShown} 件`);
    console.log(`タップしたバブル（順）:`);
    popped.forEach((p, i) => {
      console.log(`  ${String(i + 1).padStart(2)}: ${p.userId.slice(0, 12)}…  ${JSON.stringify(p.message)}`);
    });
  }
}

main()
  .then(() => process.exit(0))
  .catch((e) => {
    console.error(e);
    process.exit(1);
  });
