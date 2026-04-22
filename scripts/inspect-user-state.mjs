// 各 bubble 投稿者 UID について、users/{uid}/blocked_users を確認する。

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
const auth = admin.auth();

async function main() {
  // Auth ユーザー全員
  const usersResult = await auth.listUsers(1000);
  const allUIDs = usersResult.users.map((u) => u.uid);
  console.log(`Auth ユーザー: ${allUIDs.length} 人\n`);

  for (const uid of allUIDs) {
    const blocked = await db
      .collection("users")
      .doc(uid)
      .collection("blocked_users")
      .listDocuments()
      .catch(() => []);
    if (blocked.length > 0) {
      console.log(`${uid} がブロックしてるユーザー:`);
      for (const b of blocked) {
        console.log(`  - ${b.id}`);
      }
    }
  }

  // users コレクション構造を見る
  console.log("\n=== users コレクションのドキュメント ===");
  const userDocs = await db.collection("users").listDocuments();
  for (const uref of userDocs) {
    const subcols = await uref.listCollections();
    const snap = await uref.get();
    const data = snap.exists ? snap.data() : "(doc doesn't exist, only subcollections)";
    const subColNames = subcols.map((s) => s.id).join(", ");
    console.log(`\n${uref.id}`);
    console.log(`  data: ${JSON.stringify(data)}`);
    console.log(`  subcollections: ${subColNames || "(none)"}`);
    for (const subcol of subcols) {
      const subdocs = await subcol.listDocuments();
      console.log(`    ${subcol.id}: ${subdocs.length} docs`);
    }
  }
}

main()
  .then(() => process.exit(0))
  .catch((e) => {
    console.error(e);
    process.exit(1);
  });
