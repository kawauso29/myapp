require "net/http"

# アミティエ滋賀イベント（Ameblo）の新着記事を LINE に通知する。
# Picro 通知と同じ LINE 公式アカウント・送信先を使う。
class AmebloCheckJob < ApplicationJob
  queue_as :default

  FEED_URL = "https://rssblog.ameba.jp/amitie-shiga/rss20.xml".freeze
  SEEN_PATH = Rails.root.join("storage/ameblo_amitie_seen.json")
  KEEP_LINKS = 200

  def perform
    entries = fetch_entries
    return if entries.empty?

    seen = load_seen
    if seen.nil?
      # 初回は既存記事を既読にするだけ（過去記事を一斉通知しない）
      save_seen(entries.pluck(:link))
      return
    end

    fresh = entries.reject { |e| seen.include?(e[:link]) }.reverse
    return if fresh.empty?

    begin
      LineNotifierService.new.notify_text(build_text(fresh))
    rescue StandardError => e
      notify_error("LINE通知失敗（#{fresh.size}件未配信）: #{e.message}")
      return
    end

    save_seen(fresh.pluck(:link) + seen)
    Rails.logger.info("[AmebloCheckJob] #{fresh.size}件の新着を通知")
  end

  private

  def fetch_entries
    uri = URI(FEED_URL)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
      http.get(uri.request_uri)
    end
    unless res.is_a?(Net::HTTPSuccess)
      Rails.logger.warn("[AmebloCheckJob] RSS取得失敗: #{res.code}")
      return []
    end

    items = Nokogiri::XML(res.body).xpath("//item").map do |item|
      {
        title: item.xpath("title").text.squish,
        link: item.xpath("link").text.squish,
        published_at: Time.zone.parse(item.xpath("pubDate").text)
      }
    end
    items.select { |e| e[:link].present? }
  rescue StandardError => e
    Rails.logger.warn("[AmebloCheckJob] RSS取得エラー: #{e.class}: #{e.message}")
    []
  end

  def build_text(entries)
    lines = ["📸 アミティエのブログ更新 #{entries.size}件"]
    entries.each do |e|
      time = e[:published_at]&.in_time_zone("Asia/Tokyo")&.strftime("%-m/%-d %H:%M")
      lines << ""
      lines << [time, e[:title]].compact.join(" ")
      lines << e[:link]
    end
    lines.join("\n").truncate(5000)
  end

  def load_seen
    return nil unless File.exist?(SEEN_PATH)

    JSON.parse(File.read(SEEN_PATH))
  end

  def save_seen(links)
    FileUtils.mkdir_p(File.dirname(SEEN_PATH))
    File.write(SEEN_PATH, links.uniq.first(KEEP_LINKS).to_json)
  end

  def notify_error(message)
    Rails.logger.error("[AmebloCheckJob] #{message}")
    SlackNotifierService.notify(text: "🚨 [AmebloCheckJob] #{message}", color: :danger, channel: :error)
  rescue StandardError => e
    Rails.logger.error("[AmebloCheckJob] Slackエラー通知も失敗: #{e.message}")
  end
end
