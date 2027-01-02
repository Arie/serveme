# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe LogWorker do
  let(:user)                  { create :user, uid: '76561197960497430' }
  let(:server)                { double(:server, id: 1, rcon_auth: true, condenser: condenser, supports_mitigations?: false, provision_estimate: nil, end_estimate: nil, cloud?: false).as_null_object }
  let(:condenser)             { double.as_null_object }
  let(:reservation)           { create :reservation, user: user, logsecret: '1234567', sdr_ip: '123.123.123.123', sdr_port: '4567' }
  let(:extend_line)           { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!extend"' }
  let(:lobby_extend_line)     { '1234567L 03/29/2014 - 13:15:53: "Lobby player<3><[U:1:1337]><Red>" say "!extend"' }
  let(:extend_team_line)      { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say_team "!extend"' }
  let(:troll_line)            { '1234567L 03/29/2014 - 13:15:53: "TRoll<3><[U:0:1337]><Red>" say "!end"' }
  let(:end_line)              { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!end"' }
  let(:rcon_changelevel_line) { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!rcon changelevel cp_badlands"' }
  let(:rcon_empty_line)       { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!rcon"' }
  let(:rcon_with_quotes_line) { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!rcon mp_tournament "1""' }
  let(:web_rcon_line)         { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!webrcon"' }
  let(:timeleft_line)         { '1234567L 03/29/2014 - 13:15:53: "Troll<3><[U:1:12345]><Red>" say "!timeleft"' }
  let(:who_line)              { '1234567L 03/29/2014 - 13:15:53: "Troll<3><[U:1:12345]><Red>" say "!who"' }
  let(:who_troll)             { '1234567L 03/29/2014 - 19:15:53: "BindTroll<3><[U:1:12344]><Red>" say "!who is the best"' }
  let(:sdr_line)              { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!sdr"' }
  let(:turbine_start_line)    { '1234567L 02/07/2015 - 20:39:40: Started map "ctf_turbine" (CRC "a7e226a1ff6dd4b8d546d7d341d446dc")' }
  let(:badlands_start_line)   { '1234567L 02/07/2015 - 20:39:40: Started map "cp_badlands" (CRC "a7e226a1ff6dd4b8d546d7d341d446dc")' }
  let(:connect_normal)        { '1234567L 03/29/2014 - 13:15:53: "Normal<3><[U:1:12345]><>" connected, address "1.128.0.1:1234"' }
  let(:connect_banned_ip)     { '1234567L 03/29/2014 - 13:15:53: "Troll<3><[U:1:12345]><>" connected, address "109.81.174.1:1234"' }
  let(:connect_banned_uid)    { '1234567L 03/29/2014 - 13:15:53: "Troll<3><[U:1:153029208]><>" connected, address "1.128.0.1:1234"' }
  let(:connect_league_banned_uid) { '1234567L 03/29/2014 - 13:15:53: "Troll<3><[U:1:1127291858]><>" connected, address "1.128.0.1:1234"' }
  let(:connect_banned_uid_over_sdr) { '1234567L 03/29/2014 - 13:15:53: "Troll<3><[U:1:153029208]><>" connected, address "169.254.252.27:1234"' }
  let(:connect_allowed_uid) { '1234567L 03/29/2014 - 13:15:53: "NonTroll<3><[U:1:400545468]><>" connected, address "1.128.0.1:1234"' }
  let(:ai_command_line) { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!ai change map to process"' }
  let(:ai_command_troll_line) { '1234567L 03/29/2014 - 13:15:53: "TRoll<3><[U:0:1337]><Red>" say "!ai change map to process"' }
  let(:lock_line) { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!lock"' }
  let(:unlock_line) { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!unlock"' }
  let(:troll_lock_line) { '1234567L 03/29/2014 - 13:15:53: "TRoll<3><[U:0:1337]><Red>" say "!lock"' }
  let(:unbanall_line) { '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!unbanall"' }
  let(:troll_unbanall_line) { '1234567L 03/29/2014 - 13:15:53: "TRoll<3><[U:0:1337]><Red>" say "!unbanall"' }
  let(:password_line) { '1234567L 03/29/2014 - 13:15:53: "Player<3><[U:1:12345]><Red>" say "!password"' }
  let(:connect_bot) { '1234567L 03/29/2014 - 13:15:53: "SourceTV<1><BOT><>" connected, address "127.0.0.1:27020"' }
  let(:console_extend_line) { '1234567L 02/15/2013 - 00:09:15: "Console<0><Console><Console>" say "!extend"' }
  let(:connect_sdr_first_time) { '1234567L 03/29/2014 - 13:15:53: "FirstTimer<3><[U:1:99999]><>" connected, address "169.254.1.1:1234"' }
  let(:connect_sdr_with_history) { '1234567L 03/29/2014 - 13:15:53: "Regular<3><[U:1:88888]><>" connected, address "169.254.1.2:1234"' }

  subject(:logworker) { LogWorker.perform_async(line) }

  before do
    allow(Server).to receive(:find).with(anything).and_return(server)
    Rails.cache.clear
    Reservation.should_receive(:current).at_least(:once).and_return(Reservation)
    Reservation.should_receive(:includes).at_least(:once).with(:user).and_return(Reservation)
    Reservation.should_receive(:find_by).at_least(:once).with(id: reservation.id).and_return(reservation)
    reservation.stub(server: server)
    allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_remove)
  end

  describe 'ending reservation' do
    it 'triggers the end worker' do
      server.should_receive(:rcon_say)
      ReservationWorker.should_receive(:perform_async).with(reservation.id, 'end')
      LogWorker.perform_async(end_line)
    end

    it "doesn't trigger when someone else tries to end" do
      server.should_not_receive(:rcon_say)
      ReservationWorker.should_not_receive(:perform_async).with(reservation.id, 'end')
      LogWorker.perform_async(troll_line)
    end

    it "ignores a name that fakes the reservation owner's tag" do
      # Name: '<3><[U:1:231702]><>" say "!end', then the server adds the real tag
      spoofed_line = '1234567L 03/29/2014 - 13:15:53: "<3><[U:1:231702]><>" say "!end<4><[U:0:1337]><Blue>" say "hi"'

      server.should_not_receive(:rcon_say)
      ReservationWorker.should_not_receive(:perform_async).with(reservation.id, 'end')
      LogWorker.perform_async(spoofed_line)
    end

    it "ignores chat that fakes the reservation owner's tag" do
      spoofed_line = '1234567L 03/29/2014 - 13:15:53: "TRoll<4><[U:0:1337]><Blue>" say "x" "Arie - serveme.tf<3><[U:1:231702]><Red>" say_team "!end"'
      server.should_not_receive(:rcon_say)
      ReservationWorker.should_not_receive(:perform_async).with(reservation.id, 'end')
      LogWorker.perform_async(spoofed_line)
    end
  end

  describe 'chat faking a connect' do
    it 'ignores it instead of recording or kicking the faked player' do
      spoofed_line = '1234567L 03/29/2014 - 13:15:53: "TRoll<4><[U:0:1337]><Blue>" say "triggered "connected, address" "Victim<5><[U:1:555]><>" connected, address "6.6.6.6:27005"'
      expect { LogWorker.perform_async(spoofed_line) }.not_to change(ReservationPlayer, :count)
    end
  end

  describe 'extending reservation' do
    it 'triggers extension directly and notifies the server' do
      reservation.should_receive(:extend!).and_return(true)
      server.should_receive(:rcon_say).with(/Extended/)
      LogWorker.perform_async(extend_line)
    end

    it 'allows any player in a lobby to extend' do
      reservation.should_receive(:extend!).and_return(true)
      reservation.stub(lobby?: true)
      server.should_receive(:rcon_say).with(/Extended/)
      LogWorker.perform_async(lobby_extend_line)
    end

    it 'allows any player in premium reservation to extend' do
      reservation.should_receive(:extend!).and_return(true)
      user.stub(donator?: true)
      server.should_receive(:rcon_say).with(/Extended/)
      LogWorker.perform_async(lobby_extend_line)
    end

    it 'allows extending through team say' do
      reservation.should_receive(:extend!).and_return(true)
      user.stub(donator?: true)
      server.should_receive(:rcon_say).with(/Extended/)
      LogWorker.perform_async(extend_team_line)
    end

    it "explains when it's too early to extend" do
      reservation.should_receive(:extend!).and_return(nil)
      server.should_receive(:rcon_say).with(/Couldn't extend yet: you can extend when there's less than 1 hour left \(\d+ minutes left now\)/)
      LogWorker.perform_async(extend_line)
    end

    it 'explains when the server is booked after the reservation' do
      reservation.should_receive(:extend!).and_return(false)
      server.should_receive(:rcon_say).with("Couldn't extend your reservation: Server already booked in the selected timeframe")
      LogWorker.perform_async(extend_line)
    end

    it 'does not stack extensions when several players say !extend at once' do
      reservation.should_receive(:extend!).once.and_return(true)
      server.should_receive(:rcon_say).with(/Extended/)
      server.should_receive(:rcon_say).with(/Reservation was just extended, time left: \d+ minutes/)
      LogWorker.perform_async(extend_line)
      LogWorker.perform_async(lobby_extend_line)
    end

    it 'allows a retry right after a failed extension' do
      reservation.should_receive(:extend!).twice.and_return(nil, true)
      server.should_receive(:rcon_say).with(/Couldn't extend yet/)
      server.should_receive(:rcon_say).with(/Extended/)
      LogWorker.perform_async(extend_line)
      LogWorker.perform_async(extend_line)
    end
  end

  describe 'command prefixes and case' do
    %w[!SDR .sdr /sdr !Sdr].each do |command|
      it "recognizes #{command}" do
        server.should_receive(:rcon_say).with('SDR info: connect 123.123.123.123:4567')
        LogWorker.perform_async(%(1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "#{command}"))
      end
    end

    it 'keeps the case of rcon arguments' do
      server.should_receive(:rcon_exec).with('sv_password FooBar')
      LogWorker.perform_async('1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "!RCON sv_password FooBar"')
    end
  end

  describe 'reserver-only commands said by someone else' do
    it 'tells the player privately who can use the command' do
      reservation.stub(enable_plugins?: true)
      ReservationWorker.should_not_receive(:perform_async)
      server.should_receive(:rcon_exec).with("sm_psay #3 Only the reservation creator (#{user.name}) can use that command")
      LogWorker.perform_async(troll_line)
    end

    it 'stays silent without plugins' do
      reservation.stub(enable_plugins?: false)
      server.should_not_receive(:rcon_exec)
      server.should_not_receive(:rcon_say)
      LogWorker.perform_async(ai_command_troll_line)
    end
  end

  describe 'help, stv and typos' do
    before { reservation.stub(enable_plugins?: true) }

    it 'lists the commands privately' do
      server.should_receive(:rcon_exec).with(/\Asm_psay #3 Anyone: !timeleft/)
      server.should_receive(:rcon_exec).with(/\Asm_psay #3 Reservation creator: !rcon/)
      LogWorker.perform_async('1234567L 03/29/2014 - 13:15:53: "Player<3><[U:1:12345]><Red>" say "!help"')
    end

    it 'sends the STV connect info privately' do
      reservation.stub(public_ip: '1.2.3.4', public_tv_port: 27020, tv_password: 'tvpass', connect_sdr_ip: nil, connect_sdr_tv_port: nil)
      server.should_receive(:rcon_exec).with('sm_psay #3 STV: connect 1.2.3.4:27020 password tvpass')
      server.should_not_receive(:rcon_exec).with(/SDR STV/)
      LogWorker.perform_async('1234567L 03/29/2014 - 13:15:53: "Player<3><[U:1:12345]><Red>" say "!stv"')
    end

    it 'includes SDR STV connect info when available' do
      reservation.stub(public_ip: '1.2.3.4', public_tv_port: 27020, tv_password: 'tvpass', connect_sdr_ip: '169.254.1.1', connect_sdr_tv_port: 1234)
      server.should_receive(:rcon_exec).with('sm_psay #3 STV: connect 1.2.3.4:27020 password tvpass')
      server.should_receive(:rcon_exec).with('sm_psay #3 SDR STV: connect 169.254.1.1:1234 password tvpass')
      LogWorker.perform_async('1234567L 03/29/2014 - 13:15:53: "Player<3><[U:1:12345]><Red>" say "!stv"')
    end

    it 'suggests the closest command for a typo' do
      server.should_receive(:rcon_exec).with('sm_psay #3 Unknown command, did you mean !extend? Type !help for all commands')
      LogWorker.perform_async('1234567L 03/29/2014 - 13:15:53: "Player<3><[U:1:12345]><Red>" say "!extned"')
    end

    it 'ignores normal chat' do
      server.should_not_receive(:rcon_exec)
      LogWorker.perform_async('1234567L 03/29/2014 - 13:15:53: "Player<3><[U:1:12345]><Red>" say "gg wp"')
    end

    it 'tells the reserver to prefix rcon commands' do
      server.should_receive(:rcon_exec).with('sm_psay #3 To send rcon commands from chat, use: !rcon changelevel cp_process_f12')
      LogWorker.perform_async('1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><Red>" say "rcon changelevel cp_process_f12"')
    end
  end

  describe 'rcon' do
    it "doesn't do anything without a command" do
      server.should_not_receive(:rcon_exec)
      LogWorker.perform_async(rcon_empty_line)
    end

    it 'executes rcon commands' do
      server.should_receive(:rcon_exec).with('changelevel cp_badlands')
      LogWorker.perform_async(rcon_changelevel_line)
    end

    it 'is not afraid of quotes in the commands' do
      server.should_receive(:rcon_exec).with('mp_tournament "1"')
      LogWorker.perform_async(rcon_with_quotes_line)
    end
  end

  describe 'web rcon' do
    it "shows a message if plugins aren't enabled" do
      reservation.should_receive(:enable_plugins?).and_return(false)
      server.should_receive(:rcon_say)

      LogWorker.perform_async(web_rcon_line)

      reservation.should_receive(:enable_plugins?).and_return(true)
      server.should_not_receive(:rcon_say)

      LogWorker.perform_async(web_rcon_line)
    end
  end

  describe 'recognizing server start' do
    context 'turbine' do
      it 'saves a status indicating the server started and will change again' do
        LogWorker.perform_async(turbine_start_line)
        ReservationStatus.last.status.should include('switching map')
      end
    end

    context 'other map' do
      it 'saves a status indicating the server has started the map' do
        LogWorker.perform_async(badlands_start_line)
        ReservationStatus.last.status.should include('cp_badlands')
      end
    end
  end

  describe 'timeleft' do
    it 'returns the time left in words for the reservation' do
      server.should_receive(:rcon_say).with(/Reservation time left: \d+ minutes/)
      LogWorker.perform_async(timeleft_line)
    end
  end

  describe 'who' do
    it 'returns the name of the reserver for the reservation' do
      server.should_receive(:rcon_say).with("Reservation created by: '#{reservation.user.name}' (76561197960497430)")
      LogWorker.perform_async(who_line)
    end

    it 'should not return if there is text before or after the command' do
      server.should_not_receive(:rcon_say)
      ReservationWorker.should_not_receive(:perform_async).with("Reservation created by: '#{reservation.user.name}'")
      LogWorker.perform_async(who_troll)
    end
  end

  describe 'connects' do
    it 'bans banned IPs' do
      ReservationPlayer.should_receive(:banned_ip?).with('109.81.174.1').and_return("match invader")
      ReservationPlayer.should_receive(:banned_asn_ip?).with('109.81.174.1').and_return(false)
      server.should_receive(:rcon_exec).with('kickid 3 match invader; banid 0 [U:1:12345]; addip 0 109.81.174.1')
      LogWorker.perform_async(connect_banned_ip)
    end

    it 'doesnt ban banned IPs with whitelisted uid' do
      server.should_not_receive(:rcon_exec)
      LogWorker.perform_async(connect_allowed_uid)
    end

    it 'bans banned UIDs with reason' do
      ReservationPlayer.should_receive(:banned_uid?).with(76561198113294936).and_return("Cheating")
      server.should_receive(:rcon_exec).with('kickid 3 Cheating; banid 0 [U:1:153029208]; addip 0 1.128.0.1')
      LogWorker.perform_async(connect_banned_uid)
    end

    it 'doesnt addip a banned player connecting over SDR' do
      ReservationPlayer.should_receive(:anonymous_ip_allowed?).with(76561198113294936).at_least(:once).and_return(true)
      ReservationPlayer.should_receive(:banned_uid?).with(76561198113294936).and_return("Cheating")
      server.should_receive(:rcon_exec).with('kickid 3 Cheating; banid 0 [U:1:153029208]')
      LogWorker.perform_async(connect_banned_uid_over_sdr)
    end

    it 'shows a server message for league banned UIDs' do
      profile = instance_double(Etf2lProfile, banned?: true, league_name: 'ETF2L', ban_reason: 'Ban Evasion')
      LeagueBan.should_receive(:fetch).with(76561199087557586).and_return(profile)
      server.should_receive(:rcon_say).with('ETF2L banned player Troll connected: Ban Evasion')
      LogWorker.perform_async(connect_league_banned_uid)
    end

    it 'kicks league banned players with cheating/VAC ban reasons using fixed safe message' do
      profile = instance_double(Etf2lProfile, banned?: true, league_name: 'ETF2L', ban_reason: 'cheating')
      LeagueBan.should_receive(:fetch).with(76561199087557586).and_return(profile)
      server.should_receive(:rcon_exec).with('kickid 3 Cheating (league ban); banid 0 [U:1:1127291858]; addip 0 1.128.0.1')
      server.should_receive(:rcon_say).with('ETF2L banned player Troll connected: cheating')
      LogWorker.perform_async(connect_league_banned_uid)
    end

    it 'kicks league banned players with VAC ban reasons using fixed safe message' do
      profile = instance_double(Etf2lProfile, banned?: true, league_name: 'RGL', ban_reason: 'VAC banned user')
      LeagueBan.should_receive(:fetch).with(76561199087557586).and_return(profile)
      server.should_receive(:rcon_exec).with('kickid 3 Cheating (league ban); banid 0 [U:1:1127291858]; addip 0 1.128.0.1')
      server.should_receive(:rcon_say).with('RGL banned player Troll connected: VAC banned user')
      LogWorker.perform_async(connect_league_banned_uid)
    end

    it 'kicks league banned players with mirrored cheating bans' do
      profile = instance_double(Etf2lProfile, banned?: true, league_name: 'RGL', ban_reason: 'ETF2L Mirror Cheating Ban - First Offense')
      LeagueBan.should_receive(:fetch).with(76561199087557586).and_return(profile)
      server.should_receive(:rcon_exec).with('kickid 3 Cheating (league ban); banid 0 [U:1:1127291858]; addip 0 1.128.0.1')
      server.should_receive(:rcon_say).with('RGL banned player Troll connected: ETF2L Mirror Cheating Ban - First Offense')
      LogWorker.perform_async(connect_league_banned_uid)
    end

    it 'does not kick league banned players for assisting cheating' do
      profile = instance_double(Etf2lProfile, banned?: true, league_name: 'RGL', ban_reason: 'Assisting Cheating - First Offense')
      LeagueBan.should_receive(:fetch).with(76561199087557586).and_return(profile)
      server.should_not_receive(:rcon_exec)
      server.should_receive(:rcon_say).with('RGL banned player Troll connected: Assisting Cheating - First Offense')
      LogWorker.perform_async(connect_league_banned_uid)
    end

    it 'kicks VPN players with clean message format' do
      ReservationPlayer.should_receive(:banned_asn_ip?).with('109.81.174.1').at_least(:once).and_return(true)
      ReservationPlayer.should_receive(:whitelisted_uid?).with(76561197960278073).and_return(false)
      server.should_receive(:rcon_exec).with('kickid 3 [localhost] Please connect normally before joining with a VPN; addip 1 109.81.174.1')
      LogWorker.perform_async(connect_banned_ip)
    end

    it 'allows VPN players with normal IP history' do
      ReservationPlayer.should_receive(:banned_asn_ip?).with('1.128.0.1').at_least(:once).and_return(true)
      ReservationPlayer.should_receive(:anonymous_ip_allowed?).and_return(true)
      server.should_not_receive(:rcon_exec)
      LogWorker.perform_async(connect_normal)
    end

    it 'still bans banned UIDs that are allowed to use a VPN' do
      ReservationPlayer.should_receive(:banned_asn_ip?).with('1.128.0.1').at_least(:once).and_return(true)
      ReservationPlayer.should_receive(:anonymous_ip_allowed?).with(76561198113294936).and_return(true)
      ReservationPlayer.should_receive(:banned_uid?).with(76561198113294936).and_return("Cheating")
      server.should_receive(:rcon_exec).with('kickid 3 Cheating; banid 0 [U:1:153029208]; addip 0 1.128.0.1')
      LogWorker.perform_async(connect_banned_uid)
    end

    it 'doesnt ban others' do
      server.should_not_receive(:rcon_exec)
      LogWorker.perform_async(connect_normal)
    end

    it 'skips processing BOT connections without errors' do
      expect(ReservationPlayer).not_to receive(:banned_ip?)
      expect(ReservationPlayer).not_to receive(:banned_uid?)
      expect(server).not_to receive(:rcon_exec)
      expect(server).not_to receive(:rcon_say)

      expect { LogWorker.perform_async(connect_bot) }.not_to raise_error
    end

    it 'kicks SDR connections without normal IP history and enqueues profile check' do
      # [U:1:99999] converts to 76561197960365727
      ReservationPlayer.should_receive(:sdr_ip?).with('169.254.1.1').and_return(true)
      ReservationPlayer.should_receive(:whitelisted_uid?).with(76561197960365727).and_return(false)
      expect(CheckSdrSteamProfileWorker).to receive(:perform_async).with(kind_of(Integer))
      ReservationPlayer.should_receive(:anonymous_ip_allowed?).with(76561197960365727).and_return(false)
      server.should_receive(:rcon_exec).with('kickid 3 Please connect normally before joining with SDR; addip 1 169.254.1.1')
      LogWorker.perform_async(connect_sdr_first_time)
    end

    it 'allows SDR connections for whitelisted players without normal IP history' do
      # [U:1:99999] converts to 76561197960365727
      ReservationPlayer.should_receive(:sdr_ip?).with('169.254.1.1').at_least(:once).and_return(true)
      ReservationPlayer.should_receive(:whitelisted_uid?).with(76561197960365727).and_return(true)
      ReservationPlayer.should_not_receive(:has_connected_with_normal_ip?)
      server.should_not_receive(:rcon_exec).with(/kickid/)
      LogWorker.perform_async(connect_sdr_first_time)
    end
  end

  describe 'getting SDR info' do
    it 'sends the info through rcon' do
      server.should_receive(:rcon_say).with('SDR info: connect 123.123.123.123:4567')
      LogWorker.perform_async(sdr_line)
    end
  end

  describe 'ai commands' do
    let(:ai_handler) { instance_double(AiCommandHandler) }

    before do
      allow(AiCommandHandler).to receive(:new).and_return(ai_handler)
      allow(ai_handler).to receive(:process_request)
      allow(server).to receive(:rcon_say)
      user.groups << Group.donator_group
    end

    it 'allows the reservation owner to use AI commands' do
      expect(ai_handler).to receive(:process_request).with(
        "change map to process",
        sayer: hash_including(:name, :steam_uid)
      )
      LogWorker.perform_async(ai_command_line)
    end

    it 'accepts a space in front of the command' do
      expect(ai_handler).to receive(:process_request).with("change map to process", anything)
      LogWorker.perform_async(ai_command_line.sub('"!ai', '" !ai'))
    end
  end

  describe 'lock/unlock commands' do
    before do
      allow(FriendlyPasswordGenerator).to receive(:generate).and_return("strange-banny-123")
      allow(server).to receive(:rcon_exec).with("status").and_return("status output")
      allow(server).to receive(:rcon_exec)
      allow(server).to receive(:rcon_say)
      reservation.update(password: "original-password")
    end

    describe 'lock command' do
      it 'locks the server when not already locked' do
        expect(reservation).to receive(:update_columns).with(hash_including(locked_at: be_within(1.second).of(Time.current), original_password: "original-password"))
        expect(reservation).to receive(:update_columns).with(password: "strange-banny-123")
        expect(server).to receive(:rcon_exec).with('sv_password "strange-banny-123"')
        expect(server).to receive(:add_motd).with(reservation)
        LogWorker.perform_async(lock_line)
      end

      it 'preserves existing original_password when locking again' do
        reservation.update(original_password: "existing-original")
        expect(reservation).to receive(:update_columns).with(hash_including(locked_at: be_within(1.second).of(Time.current), original_password: "existing-original"))
        expect(reservation).to receive(:update_columns).with(password: "strange-banny-123")
        expect(server).to receive(:rcon_exec).with('sv_password "strange-banny-123"')
        expect(server).to receive(:add_motd).with(reservation)
        LogWorker.perform_async(lock_line)
      end

      it 'does not allow non-owners to lock' do
        expect(server).not_to receive(:rcon_exec).with(/sv_password/)
        LogWorker.perform_async(troll_lock_line)
      end
    end

    describe 'unlock command' do
      before do
        reservation.update(locked_at: Time.current, original_password: "original-password")
      end

      it 'unlocks the server when locked' do
        expect(reservation).to receive(:update_columns).with(locked_at: nil, password: "original-password", original_password: nil)
        expect(server).to receive(:rcon_exec).with('sv_password original-password; removeid 1')
        expect(server).to receive(:rcon_exec).with("say Server unlocked, original password restored!")
        expect(server).to receive(:add_motd).with(reservation)
        LogWorker.perform_async(unlock_line)
      end

      it 'does nothing when server is not locked' do
        reservation.update(locked_at: nil)
        expect(server).not_to receive(:rcon_exec).with(/sv_password/)
        LogWorker.perform_async(unlock_line)
      end
    end

    describe 'connect when locked' do
      before do
        reservation.update(locked_at: Time.current)
      end

      it 'bans and kicks non-owner players when server is locked' do
        expect(server).to receive(:rcon_exec).with('kickid 3 Server locked by reservation owner; banid 0 [U:1:12345]')
        LogWorker.perform_async(connect_normal)
      end

      it 'allows the reservation owner to connect when server is locked' do
        owner_connect = '1234567L 03/29/2014 - 13:15:53: "Arie - serveme.tf<3><[U:1:231702]><>" connected, address "1.128.0.1:1234"'
        expect(server).not_to receive(:rcon_exec).with(/banid/)
        LogWorker.perform_async(owner_connect)
      end
    end
  end

  describe 'unbanall command' do
    it 'unbans all players when reservation owner uses command' do
      expect(server).to receive(:rcon_exec).with('listid').and_return('ID filter list: 3 entries')
      expect(server).to receive(:rcon_exec).with('removeid 1; removeid 1; removeid 1')
      expect(server).to receive(:rcon_say).with('Unbanned 3 players')
      LogWorker.perform_async(unbanall_line)
    end

    it 'handles single ban entry' do
      expect(server).to receive(:rcon_exec).with('listid').and_return('ID filter list: 1 entry')
      expect(server).to receive(:rcon_exec).with('removeid 1')
      expect(server).to receive(:rcon_say).with('Unbanned 1 player')
      LogWorker.perform_async(unbanall_line)
    end

    it 'handles no bans' do
      expect(server).to receive(:rcon_exec).with('listid').and_return('ID filter list: empty')
      expect(server).not_to receive(:rcon_exec).with(/removeid/)
      expect(server).to receive(:rcon_say).with('No players are currently banned')
      LogWorker.perform_async(unbanall_line)
    end

    it 'handles malformed listid response' do
      expect(server).to receive(:rcon_exec).with('listid').and_return('Invalid response')
      expect(server).not_to receive(:rcon_exec).with(/removeid/)
      expect(server).to receive(:rcon_say).with('Unable to check ban list')
      LogWorker.perform_async(unbanall_line)
    end

    it 'does not allow non-owners to unban all' do
      expect(server).not_to receive(:rcon_exec).with('listid')
      LogWorker.perform_async(troll_unbanall_line)
    end
  end

  describe 'password command' do
    before do
      reservation.update(password: "test-password-123")
    end

    it 'sends password via DM when plugins are enabled' do
      expect(reservation).to receive(:enable_plugins?).and_return(true)
      expect(server).to receive(:rcon_exec).with('sm_psay #3 Server password: test-password-123')
      LogWorker.perform_async(password_line)
    end

    it 'shows error message when plugins are disabled' do
      expect(reservation).to receive(:enable_plugins?).and_return(false)
      expect(server).not_to receive(:rcon_exec).with(/sm_psay/)
      expect(server).to receive(:rcon_say).with("Password can't be sent via DM - plugins are disabled for this reservation")
      LogWorker.perform_async(password_line)
    end
  end

  describe 'mark_cloud_server_ready' do
    let(:cloud_user)        { create :user, uid: '76561197960497431' }
    let(:cloud_server)      { create :cloud_server }
    let(:cloud_reservation) { create :reservation, user: cloud_user, logsecret: '2345678', server: cloud_server, provisioned: false }
    let(:cloud_badlands_start_line) { '2345678L 02/07/2015 - 20:39:40: Started map "cp_badlands" (CRC "a7e226a1ff6dd4b8d546d7d341d446dc")' }

    before do
      # Override the outer before block stubs completely
      RSpec::Mocks.space.proxy_for(Server).reset
      RSpec::Mocks.space.proxy_for(Reservation).reset

      allow(Server).to receive(:find).with(anything).and_return(cloud_server)
      Rails.cache.clear
      Reservation.should_receive(:current).at_least(:once).and_return(Reservation)
      Reservation.should_receive(:includes).at_least(:once).with(:user).and_return(Reservation)
      Reservation.should_receive(:find_by).at_least(:once).with(id: cloud_reservation.id).and_return(cloud_reservation)
      allow(cloud_reservation).to receive(:server).and_return(cloud_server)
      allow(cloud_server).to receive(:broadcast_reservation_status)
      allow(cloud_server).to receive(:rcon_auth).and_return(true)
      allow(cloud_server).to receive(:condenser).and_return(condenser)
      allow(cloud_server).to receive(:rcon_say)
      allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
      allow(Turbo::StreamsChannel).to receive(:broadcast_remove)
    end

    it 'marks the reservation as provisioned on first log line' do
      LogWorker.perform_async(cloud_badlands_start_line)

      cloud_reservation.reload
      expect(cloud_reservation.provisioned).to be true
    end

    it 'creates a "TF2 server ready" status message' do
      LogWorker.perform_async(cloud_badlands_start_line)

      expect(ReservationStatus.where(reservation_id: cloud_reservation.id).pluck(:status)).to include('TF2 server ready')
    end

    it 'calls broadcast_reservation_status on the server' do
      expect(cloud_server).to receive(:broadcast_reservation_status)
      LogWorker.perform_async(cloud_badlands_start_line)
    end

    it 'does not create duplicate status messages when called twice' do
      # First call marks it as provisioned
      LogWorker.perform_async(cloud_badlands_start_line)

      status_count_before = ReservationStatus.where(reservation_id: cloud_reservation.id, status: 'TF2 server ready').count
      expect(status_count_before).to eq(1)

      # Second call should not create a duplicate status because provisioned is now true
      cloud_reservation.reload
      allow(Reservation).to receive(:find_by).with(id: cloud_reservation.id).and_return(cloud_reservation)

      LogWorker.perform_async(cloud_badlands_start_line)

      status_count_after = ReservationStatus.where(reservation_id: cloud_reservation.id, status: 'TF2 server ready').count
      expect(status_count_after).to eq(1)
    end
  end

  describe 'console commands' do
    it 'handles Console commands without crashing on steam ID conversion' do
      expect { LogWorker.perform_async(console_extend_line) }.not_to raise_error
    end

    it 'ignores Console commands and does not process them' do
      expect(reservation).not_to receive(:status_update)
      expect(reservation).not_to receive(:extend!)
      LogWorker.perform_async(console_extend_line)
    end
  end
end
