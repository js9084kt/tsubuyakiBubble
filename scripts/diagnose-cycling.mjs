// バブル巡回の問題を診断する。Admin SDK でユーザーと bubble を突合し、
// 「自分以外の bubble 候補」が理論上何件あるかを出す。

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
  console.error(`service-account.json not found: ${credentialPath}`);
  process.exit(1);
}

admin.initializeApp({
  credential: admin.credential.cert(serviceAccount),
});

const auth = admin.auth();
const db = admin.firestore();

async function main() {
  // 1. Firebase Auth ユーザー一覧
  console.log("\n=== Firebase Auth ユーザー ===\n");
  const usersResult = await auth.listUsers(1000);
  for (const u of usersResult.users) {
    const providers = u.providerData.map((p) => p.providerId).join(",");
    const email = u.email || u.providerData.find((p) => p.email)?.email || "(no email)";
    console.log(`UID=${u.uid}`);
    console.log(`  email: ${email}`);
    console.log(`  providers: ${providers}`);
    console.log(`  createdAt: ${u.metadata.creationTime}`);
    console.log(`  lastSignIn: ${u.metadata.lastSignInTime}`);
    console.log();
  }

  // 2. bubbles 統計
  console.log("=== bubbles 統計 ===\n");
  const snap = await db.collection("bubbles").get();
  const perUser = new Map();
  const sortedByTs = [];
  for (const doc of snap.docs) {
    const data = doc.data();
    const uid = data.userId || "(no userId)";
    perUser.set(uid, (perUser.get(uid) ?? 0) + 1);
    const tsMs =
      data.timestamp && typeof data.timestamp.toMillis === "function"
        ? data.timestamp.toMillis()
        : 0;
    sortedByTs.push({
      docId: doc.id,
      userId: uid,
      message: (data.message ?? "").slice(0, 20),
      isPrivate: data.isPrivate,
      ts: tsMs,
    });
  }
  sortedByTs.sort((a, b) => b.ts - a.ts);

  for (const [uid, count] of [...perUser.entries()].sort((a, b) => b[1] - a[1])) {
    console.log(`  ${uid}: ${count} 件`);
  }

  // 3. タイムライン上位 20 件（新しい順）
  console.log("\n=== timestamp DESC 上位 20 件 ===\n");
  for (const b of sortedByTs.slice(0, 20)) {
    const when = new Date(b.ts).toISOString().slice(0, 16).replace("T", " ");
    const priv = b.isPrivate === true ? " [PRIVATE]" : b.isPrivate === undefined ? " [missing isPrivate]" : "";
    console.log(`  ${when}  ${b.userId.slice(0, 12)}…  ${JSON.stringify(b.message)}${priv}`);
  }
  console.log();
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error("エラー:", err);
    process.exit(1);
  });
