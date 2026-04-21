// One-shot migration: bubbles コレクションの全ドキュメントで
// isPrivate フィールドが欠損しているものに isPrivate: false を足す。
//
// 事前準備:
//   1. Firebase コンソール → プロジェクト設定 → サービスアカウント →
//      「新しい秘密鍵の生成」で service-account.json をダウンロードし、
//      このスクリプトと同じ scripts/ ディレクトリに置く。
//   2. scripts/ 内で `npm install` を実行。
//
// 実行:
//   node backfill-isPrivate.mjs
//
// 実行後、service-account.json は削除して OK（再生成も可）。

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import admin from "firebase-admin";

const __dirname = dirname(fileURLToPath(import.meta.url));
const credentialPath = resolve(__dirname, "service-account.json");

let serviceAccount;
try {
  serviceAccount = JSON.parse(readFileSync(credentialPath, "utf8"));
} catch (err) {
  console.error(
    `\nservice-account.json が見つかりません (${credentialPath})\n` +
      "Firebase コンソール → プロジェクト設定 → サービスアカウントから\n" +
      "秘密鍵を生成して scripts/ に配置してください。\n"
  );
  process.exit(1);
}

admin.initializeApp({
  credential: admin.credential.cert(serviceAccount),
});

const db = admin.firestore();

const DRY_RUN = process.argv.includes("--dry-run");
const BATCH_SIZE = 400; // Firestore の batch 上限は 500

async function main() {
  console.log(DRY_RUN ? "🧪 DRY RUN mode（書き込みなし）" : "✍️  書き込みモード");
  console.log("📥 bubbles コレクションを読み込み中...");

  const snapshot = await db.collection("bubbles").get();
  console.log(`   取得: ${snapshot.size} 件`);

  const missing = snapshot.docs.filter(
    (doc) => !Object.prototype.hasOwnProperty.call(doc.data(), "isPrivate")
  );
  console.log(`   isPrivate 欠損: ${missing.length} 件`);
  console.log(`   既に isPrivate あり: ${snapshot.size - missing.length} 件`);

  if (missing.length === 0) {
    console.log("✅ 更新対象なし。終了します。");
    return;
  }

  if (DRY_RUN) {
    console.log("\n🧪 DRY RUN なのでここで終了。対象 docId を 5 件表示:");
    missing.slice(0, 5).forEach((doc) => console.log(`   - ${doc.id}`));
    return;
  }

  console.log("\n✍️  更新開始...");
  let updated = 0;
  for (let i = 0; i < missing.length; i += BATCH_SIZE) {
    const chunk = missing.slice(i, i + BATCH_SIZE);
    const batch = db.batch();
    chunk.forEach((doc) => {
      batch.update(doc.ref, { isPrivate: false });
    });
    await batch.commit();
    updated += chunk.length;
    console.log(`   ${updated} / ${missing.length} 完了`);
  }

  console.log(`\n✅ 完了: ${updated} 件に isPrivate: false を追加しました。`);
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error("❌ エラー:", err);
    process.exit(1);
  });
