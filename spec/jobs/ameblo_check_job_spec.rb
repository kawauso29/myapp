require "rails_helper"

RSpec.describe AmebloCheckJob do
  let(:job) { described_class.new }
  let(:seen_path) { Pathname(Dir.mktmpdir).join("seen.json") }
  let(:notifier) { instance_double(LineNotifierService, notify_text: nil) }
  let(:entries) do
    [
      { title: "新しい記事", link: "https://ameblo.jp/amitie-shiga/entry-2.html", published_at: Time.zone.parse("2026-12-19 11:16") },
      { title: "古い記事", link: "https://ameblo.jp/amitie-shiga/entry-1.html", published_at: Time.zone.parse("2026-12-19 10:00") }
    ]
  end

  before do
    stub_const("AmebloCheckJob::SEEN_PATH", seen_path)
    allow(LineNotifierService).to receive(:new).and_return(notifier)
    allow(job).to receive(:fetch_entries).and_return(entries)
  end

  it "初回は既読化だけして通知しない" do
    job.perform

    expect(notifier).not_to have_received(:notify_text)
    expect(JSON.parse(seen_path.read)).to match_array(entries.pluck(:link))
  end

  it "未読の記事だけ通知して既読に加える" do
    seen_path.write([entries.last[:link]].to_json)

    job.perform

    expect(notifier).to have_received(:notify_text) do |text|
      expect(text).to include("新しい記事")
      expect(text).not_to include("古い記事")
    end
    expect(JSON.parse(seen_path.read)).to include(entries.first[:link])
  end

  it "新着がなければ通知しない" do
    seen_path.write(entries.pluck(:link).to_json)

    job.perform

    expect(notifier).not_to have_received(:notify_text)
  end
end
