# syntax = docker/dockerfile:1

# .ruby-version および Gemfile の Ruby バージョンと一致させる
ARG RUBY_VERSION=3.3.14
FROM registry.docker.com/library/ruby:$RUBY_VERSION-slim AS base

WORKDIR /rails

# 本番環境設定（development / test 用 Gem を除外して軽量・セキュア化）
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    PORT="3000"

# --------------------------------------------------
# Build ステージ（C拡張ビルドやアセット事前コンパイル専用）
# --------------------------------------------------
FROM base AS build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*

COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

COPY . .

RUN bundle exec bootsnap precompile app/ lib/

# RAILS_MASTER_KEY なしで CSS / JS アセットを事前コンパイル
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

# --------------------------------------------------
# Final ステージ（本番実行用の最小構成イメージ）
# --------------------------------------------------
FROM base

# OSセキュリティパッチ適用 ＋ pg Gem 実行に必要な最小ランタイム libpq5 のみ導入
# また Ruby ベースイメージ標準同梱の古い debug Gem (リモートデバッガ) を本番環境から完全削除する
RUN apt-get update -qq && \
    apt-get upgrade -y && \
    apt-get install --no-install-recommends -y curl libpq5 && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/* && \
    gem uninstall -i /usr/local/lib/ruby/gems/3.3.0 -aIx debug

COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build /rails /rails

# Kubernetes (runAsNonRoot) でも扱いやすい固定 UID/GID 1000 の非 root ユーザーで実行
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R rails:rails db log storage tmp
USER 1000:1000

ENTRYPOINT ["/rails/bin/docker-entrypoint"]

EXPOSE 3000
CMD ["./bin/rails", "server"]
