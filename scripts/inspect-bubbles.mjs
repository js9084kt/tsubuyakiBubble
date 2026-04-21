// bubbles コレクションの統計を吐く診断用スクリプト。
// - 総件数
// - ユニーク userId 数と、各 userId の件数分布
// - isPrivate フィールドの有無分布
// - timestamp の分布（直近 7 日 / それより前）
//
// 使い方: scripts/ に service-account.json を置いた上で
//   node inspect-bubbles.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import admin from "firebase-admin";

const __dirname = dirname(fileURLToPath(import.meta.url));
const credentialPath = resolve(__dirname, "service-account.json");

let serviceAccount;
try {
  serviceAccount = JSON.parse(readFileSync(credentialPath, "utf8"));
} catch {
  console.error(`service-account.json が見つかりません (${credentialPath})`);
  process.exit(1);
}

admin.initializeApp({
  credential: admin.credential.cert(serviceAccount),
});

const db = admin.firestore();

async function main() {
  const snap = await db.collection("bubbles").get();
  const total = snap.size;
  console.log(`\n📊 bubbles コレクション診断\n`);
  console.log(`総件数: ${total}\n`);

  // userId 分布
  const userCount = new Map();
  let missingUserId = 0;
  let missingIsPrivate = 0;
  let isPrivateTrue = 0;
  let isPrivateFalse = 0;
  const now = Date.now();
  const msPerDay = 24 * 60 * 60 * 1000;
  let within3Days = 0;
  let within7Days = 0;
  let within30Days = 0;
  let older = 0;

  for (const doc of snap.docs) {
    const data = doc.data();
    const uid = data.userId;
    if (!uid) {
      missingUserId++;
    } else {
      userCount.set(uid, (userCount.get(uid) ?? 0) + 1);
    }

    if (!("isPrivate" in data)) {
      missingIsPrivate++;
    } else if (data.isPrivate === true) {
      isPrivateTrue++;
    } else {
      isPrivateFalse++;
    }

    // timestamp 分布
    const ts = data.timestamp;
    if (ts && typeof ts.toMillis === "function") {
      const age = now - ts.toMillis();
      if (age < 3 * msPerDay) within3Days++;
      else if (age < 7 * msPerDay) within7Days++;
      else if (age < 30 * msPerDay) within30Days++;
      else older++;
    }
  }

  console.log(`userId の統計`);
  console.log(`  ユニーク数: ${userCount.size}`);
  console.log(`  userId 欠損: ${missingUserId}`);
  console.log(`  分布（件数の多い順）:`);
  const sorted = [...userCount.entries()].sort((a, b) => b[1] - a[1]);
  for (const [uid, count] of sorted.slice(0, 20)) {
    const pct = ((count / total) * 100).toFixed(1);
    console.log(`    ${uid}: ${count} 件 (${pct}%)`);
  }
  if (sorted.length > 20) {
    console.log(`    ... 以下 ${sorted.length - 20} ユーザー省略`);
  }

  console.log(`\nisPrivate フィールド`);
  console.log(`  欠損: ${missingIsPrivate}`);
  console.log(`  true: ${isPrivateTrue}`);
  console.log(`  false: ${isPrivateFalse}`);

  console.log(`\ntimestamp 分布`);
  console.log(`  直近 3 日以内: ${within3Days}`);
  console.log(`  3-7 日: ${within7Days}`);
  console.log(`  7-30 日: ${within30Days}`);
  console.log(`  30 日以上前: ${older}`);
  console.log();
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error("❌ エラー:", err);
    process.exit(1);
  });
