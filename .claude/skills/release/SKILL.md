---
name: release
description: ex_msgpax の新しいバージョンをリリースする手順。バージョン番号の決定、README の更新、mix version によるコミットとタグ付け、プッシュ、Hex への公開、GitHub Release の作成を扱う。「リリースして」「バージョンを上げて」「0.4.0 を出したい」「Hex に公開」「タグを打って」「リリースノートを書いて」といった依頼では必ずこのスキルを使う。
---

# リリース

公開した版は、1時間を過ぎると取り消しも上書きもできない。そのため確認を先に済ませ、プッシュ、Hex への公開、GitHub Release の作成は、それぞれユーザーの了承を得てから行う。

## 1. 前提の確認

```bash
git switch main && git pull --ff-only
git status -sb
mix version --info
git log --oneline "$(git describe --tags --abbrev=0)"..HEAD
gh run list --branch main --limit 1
mix test
```

- `mix.exs` に未コミットの変更があると `mix version` は動かない。勝手に戻さず、扱いをユーザーに確認する。
- 前回のタグ以降の変更、CIとテストの成功を確認する。

## 2. バージョンの決定

1.0 未満なので、利用者の `~> 0.3.0` という指定では `0.3.x` だけが自動で入る。互換性のない変更をパッチ版に入れると、利用者の環境が予告なく壊れる。

| 変更 | 上げる桁 |
|---|---|
| 互換性のない変更(戻り値や例外の種類、パック後の形式など)、機能追加 | マイナー(0.3.0 → 0.4.0) |
| 互換性を保つ修正だけ | パッチ(0.3.0 → 0.3.1) |

コミット本文とPRの Compatibility も読んで判断し、理由を添えて提案し、了承を得る。

## 3. README の更新

`mix version` が書き換えるのは `mix.exs` だけなので、README のインストール例 `{:ex_msgpax, "~> X.Y.Z"}` は手で新しい版に合わせる。README はパッケージにも入るため、タグを打つ前に `main` へ入れておく。変更の進め方は fix-to-pr スキルに従う。

## 4. 公開内容の確認

```bash
mix hex.build --unpack -o <リポジトリ外の一時ディレクトリ>
mix docs
```

パッケージに余計なファイルがないこと、ドキュメント生成で警告が出ないことを確認する。

## 5. バージョン更新とタグ付け

```bash
mix version --minor   # または --patch
git show --stat HEAD
git describe --tags --exact-match
```

`mix.exs` の更新、`new version X.Y.Z` のコミット、注釈付きタグ `vX.Y.Z` の作成までが一度に行われる。このコミットメッセージは `mix.exs` の `versioning` で決めた形式なので、Conventional Commits に直さない。プッシュはされない。

## 6. プッシュ

了承を得てから、コミットとそのタグだけを送る。

```bash
git push origin main vX.Y.Z
gh run list --branch main --limit 1
```

CI の成功を確認してから公開に進む。

## 7. Hex への公開

`mix hex.publish` は認証と確認の入力を求めるので、ユーザー自身の端末で実行してもらう。`--yes` で確認を飛ばさない。

公開後に `mix hex.info ex_msgpax` で新しい版が出ていることを確認する。問題が見つかった場合、1時間以内なら `mix hex.publish --revert X.Y.Z` で取り消せる。これもユーザーの判断を仰ぐ。

## 8. GitHub Release の作成

Hex で新しい版を確認できてから作る。利用者が更新時に影響を知る場所になるので、互換性のない変更を最初に書く。

```bash
gh pr list --state merged --base main --limit 50 --json number,title,body,mergedAt
gh release create vX.Y.Z --verify-tag --title "vX.Y.Z" --notes-file <ファイル>
gh release view vX.Y.Z
```

- 前回のタグ以降にマージしたPRの Summary と Compatibility をもとに、英語で書く。
- 次の見出しのうち、該当するものだけを使う: Breaking changes、Added、Fixed、Upgrading。
- 互換性のない変更には、以前の挙動と今の挙動を両方書く。パック後の形式が変わったかどうかも、`git diff vA.B.C vX.Y.Z -- lib/` で確かめて書く。
- 各項目にPRの番号(`#<番号>`)を付け、末尾に `https://github.com/khattori/ex_msgpax/compare/vA.B.C...vX.Y.Z` を載せる(`vA.B.C` は前回のタグ)。
- CIやスキルの変更など、利用者に影響しないものは載せない。
- `--verify-tag` は、タグがGitHubにないときに失敗させるため。付けないと、その場で新しいタグが作られ、保護設定により消せなくなる。

最後に、版、タグ、CIの結果、Hex での公開の状態、GitHub Release のURLを報告する。
