// 「既に全ての他人バブルを既読」状態からの挙動をシミュレート。
// これが現実の user の状態に近い（テスト重ねてるので）。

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
const MAX_BUBBLE_COUNT = 7;
const MAX_PER_AUTHOR = 3;
const TAP_COUNT = 40;

async function main() {
  const snap = await db
    .collection("bubbles")
    .where("isPrivate", "==", false)
    .orderBy("timestamp", "desc")
    .limit(100)
    .get();

  const pool = snap.docs.map((d) => ({
    docId: d.id,
    userId: d.data().userId,
    message: (d.data().message ?? "").slice(0, 20),
    ts: d.data().timestamp?.toMillis() ?? 0,
  }));

  // FF7toq 視点 + 全既読
  const myUID = "FF7toqKotnZOwkjShZWp6Rj7mzJ3";
  const othersPool = pool.filter((b) => b.userId !== myUID);

  // 既読リスト（タップ順 = 古い順、末尾が最新既読）をアルファベット順で初期化
  let seenList = othersPool.map((b) => b.docId);  // 全既読

  function seenRank() {
    const rank = new Map();
    seenList.forEach((id, i) => rank.set(id, i));
    return rank;
  }

  const display = [];

  function pickOne(excluding) {
    const seenSet = new Set(seenList);
    const unseen = othersPool.filter((b) => !seenSet.has(b.docId));
    const seen = othersPool.filter((b) => seenSet.has(b.docId));
    const rank = seenRank();
    // 既読は LRU 昇順（古く見たものが先）
    seen.sort((a, b) => (rank.get(a.docId) ?? Infinity) - (rank.get(b.docId) ?? Infinity));

    for (const b of [...unseen, ...seen]) {
      if (excluding.has(b.docId)) continue;
      const sameAuthor = display.filter((d) => d.userId === b.userId).length;
      if (sameAuthor >= MAX_PER_AUTHOR) continue;
      return b;
    }
    return null;
  }

  // 初期 bootstrap
  for (let i = 0; i < MAX_BUBBLE_COUNT - 1; i++) {
    const excluding = new Set(display.map((d) => d.docId));
    const p = pickOne(excluding);
    if (!p) break;
    display.push(p);
  }

  console.log("全既読状態からの bootstrap (6 件):");
  for (const b of display) console.log(`  ${b.userId.slice(0, 12)}…  ${JSON.stringify(b.message)}`);

  const tapOrder = [];
  for (let i = 0; i < TAP_COUNT; i++) {
    if (display.length === 0) break;
    const popped = display.shift();
    tapOrder.push(popped);
    // markSeen: 既存を末尾に移す
    seenList = seenList.filter((id) => id !== popped.docId);
    seenList.push(popped.docId);

    const excluding = new Set(display.map((d) => d.docId));
    excluding.add(popped.docId);
    const next = pickOne(excluding);
    if (next) display.push(next);
  }

  const unique = new Set(tapOrder.map((t) => t.docId)).size;
  console.log(`\n${TAP_COUNT} タップ後、ユニーク: ${unique} 件\n`);
  console.log("タップ順:");
  tapOrder.forEach((p, i) =>
    console.log(`  ${String(i + 1).padStart(2)}: ${p.userId.slice(0, 12)}…  ${JSON.stringify(p.message)}`)
  );
}

main()
  .then(() => process.exit(0))
  .catch((e) => {
    console.error(e);
    process.exit(1);
  });
