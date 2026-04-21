# Maintenance scripts

iOS アプリ本体のビルドには含まれない、1 回だけ流すメンテナンス用の Node スクリプト置き場。

## 共通の事前準備

1. Firebase コンソールを開き、対象プロジェクトを選択
2. ⚙️（プロジェクト設定）→ 「**サービスアカウント**」タブ
3. 「**新しい秘密鍵の生成**」ボタン → JSON ファイルがダウンロードされる
4. ダウンロードしたファイルを `scripts/service-account.json` にリネームして配置
5. `scripts/` 内で `npm install` を 1 回実行

> ⚠️ `service-account.json` は `.gitignore` 済みですが、**絶対にコミット・共有しないでください**。
> 実行が終わったら削除推奨（必要になったらまた生成できます）。

## 各スクリプト

### `backfill-isPrivate.mjs`

`bubbles` コレクション内で `isPrivate` フィールドが欠損しているドキュメントに `isPrivate: false` を書き込みます。

```bash
# ドライラン（件数確認だけ、書き込みなし）
node backfill-isPrivate.mjs --dry-run

# 本番実行
node backfill-isPrivate.mjs
```
