# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe Mcp::Tools::SearchReservationLogsTool do
  describe "class methods" do
    it "has the correct tool name" do
      expect(described_class.tool_name).to eq("search_reservation_logs")
    end

    it "has a description" do
      expect(described_class.description).to be_a(String)
      expect(described_class.description).not_to be_empty
    end

    it "requires admin role" do
      expect(described_class.required_role).to eq(:admin)
    end

    it "has an input schema with reservation_id and steam_uid properties" do
      schema = described_class.input_schema

      expect(schema[:type]).to eq("object")
      expect(schema[:properties]).to have_key(:reservation_id)
      expect(schema[:properties]).to have_key(:steam_uid)
      expect(schema[:properties]).to have_key(:reservations_limit)
      expect(schema[:properties]).to have_key(:search_term)
      expect(schema[:properties]).to have_key(:context_lines)
      expect(schema[:properties]).to have_key(:max_results)
      expect(schema[:properties]).to have_key(:offset)
    end
  end

  describe "#execute" do
    let(:admin_user) { create(:user, :admin) }
    let(:tool) { described_class.new(admin_user) }
    let(:server) { create(:server) }
    let!(:reservation) do
      create(:reservation, server: server, logsecret: "testsecret123")
    end

    let(:log_dir) { Rails.root.join("log", "streaming") }
    let(:log_file) { log_dir.join("#{reservation.logsecret}.log") }

    let(:log_content) do
      <<~LOG
        L 01/15/2026 - 20:00:01: Log file started
        L 01/15/2026 - 20:00:02: "PlayerOne<2><[U:1:12345]><>" connected, address "192.168.1.100:27005"
        L 01/15/2026 - 20:00:03: "PlayerTwo<3><[U:1:67890]><>" connected, address "10.0.0.50:27005"
        L 01/15/2026 - 20:00:04: "PlayerOne<2><[U:1:12345]><Unassigned>" joined team "Red"
        L 01/15/2026 - 20:00:05: "PlayerOne<2><[U:1:12345]><Red>" changed role to "scout"
        L 01/15/2026 - 20:00:06: "PlayerOne<2><[U:1:12345]><Red>" spawned as "scout"
        L 01/15/2026 - 20:00:10: "PlayerOne<2><[U:1:12345]><Red>" say "gg"
        L 01/15/2026 - 20:00:11: "PlayerTwo<3><[U:1:67890]><Blue>" say "gg wp"
        L 01/15/2026 - 20:00:15: "PlayerOne<2><[U:1:12345]><Red>" killed "PlayerTwo<3><[U:1:67890]><Blue>" with "scattergun"
        L 01/15/2026 - 20:00:16: "PlayerTwo<3><[U:1:67890]><Blue>" triggered "damage" against "PlayerOne<2><[U:1:12345]><Red>" (damage "50")
        L 01/15/2026 - 20:00:17: "PlayerOne<2><[U:1:12345]><Red>" triggered "shot_fired" (weapon "scattergun")
        L 01/15/2026 - 20:00:18: "PlayerOne<2><[U:1:12345]><Red>" triggered "shot_hit" (weapon "scattergun")
        L 01/15/2026 - 20:00:19: "PlayerTwo<3><[U:1:67890]><Blue>" triggered "healed" against "PlayerOne<2><[U:1:12345]><Red>" (healing "24")
        L 01/15/2026 - 20:00:20: Log file closed
      LOG
    end

    before do
      FileUtils.mkdir_p(log_dir)
      File.write(log_file, log_content)
    end

    after do
      File.delete(log_file) if File.exist?(log_file)
    end

    context "with valid reservation and search term" do
      it "returns matching lines" do
        result = tool.execute(reservation_id: reservation.id, search_term: "PlayerOne")

        expect(result[:reservation_id]).to eq(reservation.id)
        expect(result[:lines]).to be_an(Array)
        expect(result[:lines].size).to eq(5)
        expect(result[:match_count]).to eq(5)
        expect(result[:lines]).to all(include("PlayerOne"))
      end

      it "searches case-insensitively" do
        result = tool.execute(reservation_id: reservation.id, search_term: "playerone")

        expect(result[:lines].size).to eq(5)
      end

      it "finds chat messages" do
        result = tool.execute(reservation_id: reservation.id, search_term: "say \"gg")

        expect(result[:lines].size).to eq(2)
      end

      it "keeps matching past a NUL byte from the engine" do
        File.write(log_file, "L 01/15/2026 - 20:00:00: [SteamNetworkingSockets] stats \0 message\n#{log_content}")

        result = tool.execute(reservation_id: reservation.id, search_term: "PlayerOne")

        expect(result[:lines].size).to eq(5)
      end

      it "treats a search term starting with dashes as text, not as an rg option" do
        expect(IO).to receive(:popen).with(array_including("-e", "--pre=/bin/sh", "--")).and_call_original

        result = tool.execute(reservation_id: reservation.id, search_term: "--pre=/bin/sh")

        expect(result[:lines]).to be_empty
      end
    end

    context "with no search term" do
      it "returns only relevant log lines" do
        result = tool.execute(reservation_id: reservation.id)

        expect(result[:reservation_id]).to eq(reservation.id)
        expect(result[:lines]).to be_an(Array)
        expect(result[:lines].size).to eq(9)
        expect(result[:lines].none? { |l| l.include?('" killed "') }).to be true
        expect(result[:lines].none? { |l| l.include?('triggered "damage"') }).to be true
        expect(result[:lines].none? { |l| l.include?('triggered "shot_fired"') }).to be true
        expect(result[:lines].none? { |l| l.include?('triggered "shot_hit"') }).to be true
        expect(result[:lines].none? { |l| l.include?('triggered "healed"') }).to be true
        expect(result[:truncated]).to be false
      end
    end

    context "with context_lines parameter" do
      it "includes context around matches" do
        result = tool.execute(reservation_id: reservation.id, search_term: "Log file started", context_lines: 1)

        expect(result[:lines]).to be_an(Array)
        expect(result[:lines].size).to be > 1
      end
    end

    context "with max_results cap" do
      it "limits the number of results" do
        result = tool.execute(reservation_id: reservation.id, search_term: "PlayerOne", max_results: 3)

        expect(result[:lines].size).to eq(3)
        expect(result[:truncated]).to be true
      end

      it "limits tail output when no search term" do
        result = tool.execute(reservation_id: reservation.id, max_results: 3)

        expect(result[:lines].size).to eq(3)
        expect(result[:truncated]).to be true
      end
    end

    context "with offset parameter" do
      it "skips matches when searching" do
        all_results = tool.execute(reservation_id: reservation.id, search_term: "PlayerOne")
        offset_results = tool.execute(reservation_id: reservation.id, search_term: "PlayerOne", offset: 2)

        expect(offset_results[:lines].size).to eq(3)
        expect(offset_results[:lines]).to eq(all_results[:lines][2..])
        expect(offset_results[:offset]).to eq(2)
        expect(offset_results[:truncated]).to be false
      end

      it "paginates search results with offset and max_results" do
        page1 = tool.execute(reservation_id: reservation.id, search_term: "20:00", max_results: 5, offset: 0)
        page2 = tool.execute(reservation_id: reservation.id, search_term: "20:00", max_results: 5, offset: 5)

        expect(page1[:lines].size).to eq(5)
        expect(page1[:truncated]).to be true
        expect(page2[:lines].size).to eq(4)
        expect(page2[:truncated]).to be false
      end

      it "returns empty when offset exceeds matches" do
        result = tool.execute(reservation_id: reservation.id, search_term: "PlayerOne", offset: 100)

        expect(result[:lines]).to be_empty
        expect(result[:truncated]).to be false
      end

      it "reads from offset when tailing without search term" do
        result = tool.execute(reservation_id: reservation.id, offset: 2, max_results: 3)

        expect(result[:lines].size).to eq(3)
        expect(result[:offset]).to eq(2)
        expect(result[:lines].first).to include("PlayerTwo")
        expect(result[:truncated]).to be true
      end
    end

    context "with non-existent reservation" do
      it "returns error" do
        result = tool.execute(reservation_id: 999999)

        expect(result[:error]).to include("not found")
      end
    end

    context "with reservation that has no log file" do
      let(:other_server) { create(:server, name: "No Log Server") }
      let!(:no_log_reservation) do
        create(:reservation, server: other_server, logsecret: "nonexistent_secret")
      end

      it "returns error" do
        result = tool.execute(reservation_id: no_log_reservation.id)

        expect(result[:error]).to include("No log file found")
      end
    end

    context "with neither reservation_id nor steam_uid" do
      it "returns error" do
        result = tool.execute({})

        expect(result[:error]).to include("Either reservation_id or steam_uid is required")
      end
    end

    context "with reservation that has no logsecret" do
      let(:another_server) { create(:server, name: "No Secret Server") }
      let!(:no_secret_reservation) do
        res = create(:reservation, server: another_server)
        res.update_columns(logsecret: nil)
        res.reload
      end

      it "returns error" do
        result = tool.execute(reservation_id: no_secret_reservation.id)

        expect(result[:error]).to include("No log file found")
      end
    end

    context "with steam_uid parameter" do
      # 76561198012345678 maps to [U:1:52079950]
      let(:player_uid) { "76561198012345678" }
      let(:player_steam_id3) { "[U:1:52079950]" }
      let(:server2) { create(:server, name: "Second Server") }
      let!(:reservation2) do
        create(:reservation, server: server2, logsecret: "testsecret456")
      end
      let!(:reservation_player1) do
        create(:reservation_player,
          reservation: reservation,
          steam_uid: player_uid,
          ip: "192.168.1.100",
          name: "TestPlayer"
        )
      end
      let!(:reservation_player2) do
        create(:reservation_player,
          reservation: reservation2,
          steam_uid: player_uid,
          ip: "192.168.1.100",
          name: "TestPlayer"
        )
      end

      let(:log_content) do
        <<~LOG
          L 01/15/2026 - 20:00:01: Log file started
          L 01/15/2026 - 20:00:02: "TestPlayer<2><#{player_steam_id3}><>" connected, address "192.168.1.100:27005"
          L 01/15/2026 - 20:00:03: "OtherPlayer<3><[U:1:67890]><>" connected, address "10.0.0.50:27005"
          L 01/15/2026 - 20:00:10: "TestPlayer<2><#{player_steam_id3}><Red>" say "gg"
          L 01/15/2026 - 20:00:11: "OtherPlayer<3><[U:1:67890]><Blue>" say "gg wp"
          L 01/15/2026 - 20:00:20: Log file closed
        LOG
      end

      let(:log_file2) { log_dir.join("#{reservation2.logsecret}.log") }
      let(:log_content2) do
        <<~LOG
          L 01/16/2026 - 20:00:01: Log file started
          L 01/16/2026 - 20:00:02: "TestPlayer<2><#{player_steam_id3}><>" connected, address "192.168.1.100:27005"
          L 01/16/2026 - 20:00:10: "TestPlayer<2><#{player_steam_id3}><Red>" say "hello"
          L 01/16/2026 - 20:00:11: "OtherPlayer<3><[U:1:67890]><Blue>" say "yo"
          L 01/16/2026 - 20:00:20: Log file closed
        LOG
      end

      before do
        File.write(log_file2, log_content2)
      end

      after do
        File.delete(log_file2) if File.exist?(log_file2)
      end

      it "searches across multiple reservations and filters by player" do
        result = tool.execute(steam_uid: player_uid, search_term: "say")

        expect(result[:steam_uid]).to eq(player_uid)
        expect(result[:steam_id3]).to eq(player_steam_id3)
        expect(result[:reservations_searched]).to eq(2)
        expect(result[:total_match_count]).to eq(2)
        expect(result[:truncated]).to be false
        expect(result[:results_by_reservation]).to be_an(Array)
        expect(result[:results_by_reservation].size).to eq(2)
        all_lines = result[:results_by_reservation].flat_map { |r| r[:lines] }
        expect(all_lines).to all(include(player_steam_id3))
        expect(all_lines.none? { |l| l.include?("[U:1:67890]") }).to be true
      end

      it "applies max_results as a global cap across all reservations" do
        result = tool.execute(steam_uid: player_uid, search_term: "say", max_results: 1)

        total_lines = result[:results_by_reservation].sum { |r| r[:lines].size }
        expect(total_lines).to eq(1)
        expect(result[:truncated]).to be true
      end

      it "pages through matches across reservations with offset" do
        page1 = tool.execute(steam_uid: player_uid, search_term: "say", max_results: 1)
        page2 = tool.execute(steam_uid: player_uid, search_term: "say", max_results: 1, offset: 1)
        page3 = tool.execute(steam_uid: player_uid, search_term: "say", max_results: 1, offset: 2)

        lines = [ page1, page2 ].map { |page| page[:results_by_reservation].flat_map { |r| r[:lines] } }
        expect(lines.map(&:size)).to eq([ 1, 1 ])
        expect(lines.flatten.uniq.size).to eq(2)
        expect(page3[:results_by_reservation]).to eq([])
        expect(page3[:reservations_searched]).to eq(2)
      end

      it "reaches older reservations with reservations_offset" do
        reservation.update_columns(starts_at: 2.days.ago, ends_at: 2.days.ago + 1.hour)
        reservation2.update_columns(starts_at: 1.day.ago, ends_at: 1.day.ago + 1.hour)

        newest = tool.execute(steam_uid: player_uid, search_term: "say", reservations_limit: 1)
        older = tool.execute(steam_uid: player_uid, search_term: "say", reservations_limit: 1, reservations_offset: 1)

        expect(newest[:results_by_reservation].map { |r| r[:reservation_id] }).to eq([ reservation2.id ])
        expect(older[:results_by_reservation].map { |r| r[:reservation_id] }).to eq([ reservation.id ])
      end

      it "requires search_term with steam_uid" do
        result = tool.execute(steam_uid: player_uid)

        expect(result[:error]).to include("search_term is required")
      end

      it "returns empty when player has no reservations" do
        result = tool.execute(steam_uid: "76561198099999999", search_term: "test")

        expect(result[:reservations_searched]).to eq(0)
        expect(result[:results_by_reservation]).to eq([])
      end

      it "skips reservations without log files" do
        File.delete(log_file2) if File.exist?(log_file2)

        result = tool.execute(steam_uid: player_uid, search_term: "say")

        expect(result[:reservations_searched]).to eq(1)
      end
    end
  end
end
