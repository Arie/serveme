# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe Reservation do
  context 'with a custom whitelist' do
    it 'saves a new custom whitelist from whitelist.tf' do
      request = double(body: 'the whitelist', success?: true)
      connection = double
      connection.should_receive(:get).with(anything).and_return(request)
      Faraday.should_receive(:new).with(anything).and_return(connection)
      reservation = build(:reservation, custom_whitelist_id: 103)
      reservation.valid?
      WhitelistTf.find_by_tf_whitelist_id(103).content.should == 'the whitelist'
    end

    it 'updates the whitelist' do
      request = double(body: '104 the whitelist', success?: true)
      connection = double
      connection.should_receive(:get).with(anything).and_return(request)
      Faraday.should_receive(:new).with(anything).and_return(connection)
      reservation = create :reservation

      reservation.custom_whitelist_id = 104
      reservation.valid?

      WhitelistTf.find_by_tf_whitelist_id(104).content.should == '104 the whitelist'
    end
  end

  describe 'passwords' do
    it 'wont allow passwords that are too long' do
      too_long = 'a' * 61
      just_right = 'b' * 60

      reservation = build(:reservation)

      reservation.password = too_long
      reservation.should have(1).error_on(:password)

      reservation.password = just_right
      reservation.should have(:no).error_on(:password)
    end

    it 'wont allow passwords with invalid characters' do
      reservation = build(:reservation)
      valid_pw = 'A' * 10

      # Test a sample of valid characters
      valid_samples = [ 'a', 'Z', '0', '!', '@', '-', ' ', '#' ]
      valid_samples.each do |char|
        reservation.password = "#{valid_pw}#{char}"
        reservation.should have(:no).error_on(:password)
      end

      # Test all invalid characters (smaller set)
      invalid_chars = [ '"', '💩', ';', '%', '\\', '/' ]
      invalid_chars.each do |char|
        reservation.password = "#{valid_pw}#{char}"
        reservation.should have(1).error_on(:password)
      end
    end
  end

  describe '#tv_password' do
    it 'should have a default tv_password' do
      subject.tv_password.should eql 'tv'
    end

    it 'returns the entered tv_password if available' do
      subject.tv_password = 'tvtvtv'
      subject.tv_password.should eql 'tvtvtv'
    end

    it 'returns the default password if the tv_password is an empty string' do
      subject.tv_password = ''
      subject.tv_password.should eql 'tv'
    end
  end

  describe '#tv_relaypassword' do
    it 'should have a default tv_relaypassword' do
      subject.tv_relaypassword.should eql 'tv'
    end

    it 'returns the entered tv_relaypassword if available' do
      subject.tv_relaypassword = 'relay'
      subject.tv_relaypassword.should eql 'relay'
    end

    it 'returns the default password if the tv_relaypassword is an empty string' do
      subject.tv_relaypassword = ''
      subject.tv_relaypassword.should eql 'tv'
    end
  end

  describe '#server_name' do
    it 'has the nickname in it' do
      subject.stub(:server).and_return(mock_model(Server, name: 'Server Name'))
      subject.stub(:id).and_return(1337)
      subject.server_name.should eql "#{SITE_HOST} (#1337)"
    end
  end

  describe '#zipfile_name' do
    it 'generates a unique zipfile name' do
      subject.stub(:user).and_return(mock_model(User, uid: '1234', nickname: 'Nick Name'))
      subject.stub(:id).and_return(1)
      subject.stub(:server_id).and_return(2)
      subject.stub(:formatted_starts_at).and_return('3')
      subject.stub(:starts_at).and_return(Time.now)
      subject.zipfile_name.should eql '1234-1-2-3.zip'
    end
  end

  describe '#formattted_starts_at' do
    it 'uses the UTC time' do
      starts_at = Time.now.utc
      subject.stub(:starts_at).and_return(starts_at)
      month_number = format('%02d', starts_at.month)
      day_number = format('%02d', starts_at.day)
      subject.formatted_starts_at.should == "#{starts_at.year}#{month_number}#{day_number}"
    end
  end

  describe '#active?' do
    it 'is active when it is now and provisioned' do
      subject.stub(now?: true,
                   provisioned?: true)
      subject.should be_active
    end
  end

  describe '#now?' do
    it 'is now when current time is between starts and end time' do
      subject.stub(starts_at: 1.minute.ago,
                   ends_at: 1.minute.from_now)
      subject.should be_now
    end
  end

  describe '#stv_watchable?' do
    it 'is watchable while running on a server without SDR' do
      reservation = create(:reservation, starts_at: 5.minutes.ago, ends_at: 1.hour.from_now)
      expect(reservation).to be_stv_watchable
      reservation.server.update!(sdr: true)
      expect(reservation).not_to be_stv_watchable
    end

    it 'is not watchable before it starts' do
      expect(create(:reservation, starts_at: 1.hour.from_now, ends_at: 2.hours.from_now)).not_to be_stv_watchable
    end
  end

  describe '#past?' do
    it 'is in the past when the end time is in the past' do
      subject.stub(ends_at: 1.second.ago)
      subject.should be_past
    end
  end

  describe '#future?' do
    it 'is in the future when the start time is in the future' do
      subject.stub(starts_at: 1.minute.from_now)
      subject.should be_future
    end
  end

  describe 'duration' do
    it 'calculates duration from start and end times before validation' do
      reservation = create :reservation, starts_at: 1.hour.from_now, ends_at: 3.hours.from_now
      reservation.duration.to_i.should eql(2 * 60 * 60)
    end
  end

  describe 'democheck_mode' do
    it 'defaults to kick when not provided' do
      reservation = create :reservation
      expect(reservation.democheck_mode).to eql('kick')
    end

    it 'falls back to kick when explicitly set to nil (e.g. democheck_mode: null in the API body)' do
      reservation = create :reservation, democheck_mode: nil
      expect(reservation.reload.democheck_mode).to eql('kick')
    end

    it 'is invalid (not a raised ArgumentError) when set to an unknown value' do
      reservation = create :reservation
      expect { reservation.democheck_mode = 'Warn' }.not_to raise_error
      expect(reservation).not_to be_valid
      expect(reservation.errors[:democheck_mode]).to be_present
    end

    it 'keeps an explicitly chosen mode' do
      reservation = create :reservation, democheck_mode: 'warn'
      expect(reservation.reload.democheck_mode).to eql('warn')
    end
  end

  describe '#extend!' do
    it 'allows a user to extend a reservation by 1 hour when the end of the reservation is near' do
      old_reservation_end_time = 40.minutes.from_now
      reservation = create :reservation, starts_at: Time.current, ends_at: old_reservation_end_time, provisioned: true
      expect { reservation.extend! }.to(change { reservation.ends_at })
    end

    it 'resets the idle timer when extending' do
      old_reservation_end_time = 40.minutes.from_now
      reservation = create :reservation, starts_at: Time.current, ends_at: old_reservation_end_time, provisioned: true, inactive_minute_counter: 20
      expect { reservation.extend! }.to change { reservation.inactive_minute_counter }.from(20).to(0)
    end

    it 'does not extend a reservation that hasnt been provisioned yet' do
      old_reservation_end_time = 40.minutes.from_now
      reservation = create :reservation, starts_at: Time.current, ends_at: old_reservation_end_time, provisioned: false
      expect { reservation.extend! }.not_to(change { reservation.ends_at })
    end

    it "does not extend when there's more than an hour left on the reservation" do
      old_reservation_end_time = 61.minutes.from_now
      reservation = create :reservation, starts_at: Time.current, ends_at: old_reservation_end_time, provisioned: true

      expect { reservation.extend! }.not_to(change { reservation.ends_at })
    end
  end

  describe '#cancellable?' do
    it "should be cancellable when the reservation hasn't started yet" do
      subject.stub(future?: true)
      subject.should be_cancellable
    end

    it "should not be cancellable when the reservation is supposed to be active, but isn't provisioned yet" do
      subject.stub(now?: true,
                   future?: false,
                   provisioned?: false)
      subject.should_not be_cancellable
    end

    it "should not be cancellable when it's active and provisioned" do
      subject.stub(now?: true,
                   future?: false,
                   provisioned?: true)
      subject.should_not be_cancellable
    end
  end

  context 'reservation worker' do
    describe '#start_reservation' do
      it 'should tell the worker to start the reservation' do
        reservation = create :reservation
        ReservationWorker.should_receive(:perform_async).with(reservation.id, 'start')
        reservation.start_reservation
      end

      it 'should wait if a previous reservation is not fully ended' do
        reservation = create :reservation
        previous_reservation = create(:reservation)
        previous_reservation.update_columns(server_id: reservation.server_id, starts_at: 2.hours.ago, ends_at: reservation.starts_at)

        reservation.start_reservation

        expect(reservation.reservation_statuses.map(&:status)).to include 'Waiting for other reservation on server to end fully'
      end
    end

    describe '#update_reservation' do
      it 'should tell the worker to start the reservation' do
        reservation = create :reservation
        ReservationWorker.should_receive(:perform_async).with(reservation.id, 'update')
        reservation.update_reservation
      end
    end

    describe '#end_reservation' do
      it 'should tell the worker to end the reservation' do
        reservation = create :reservation
        ReservationWorker.should_receive(:perform_async).with(reservation.id, 'end')
        reservation.end_reservation
      end
    end
  end

  context 'validations' do
    it 'verifies the server is reservable by the user' do
      users_group = create :group,  name: "User's group"
      other_group = create :group,  name: "Not User's group"
      user = create :user
      user.groups << users_group
      free_server_other_group = create :server, name: "free server not in user's group"
      free_server_other_group.groups << other_group

      reservation = build :reservation, server: free_server_other_group
      reservation.should have(1).error_on(:server_id)
      reservation.errors.full_messages.should include 'Server is not available for you'
    end

    it 'allows user to update reservation' do
      user                        = create :user
      reservation                 = create :reservation, user: user

      reservation.password = 'new password'
      reservation.should have(:no).errors_on(:server_id)
    end

    it 'validates the chronologicality of the times' do
      reservation = build :reservation, starts_at: Time.current, ends_at: 29.minutes.from_now
      reservation.should have(1).error_on(:ends_at)
      reservation.errors.full_messages.should include 'Ends at needs to be at least 30 minutes after start time'
      reservation.ends_at = 30.minutes.from_now
      reservation.should have(:no).error_on(:ends_at)
    end

    it 'validates the start time is not too far in the past when creating a new reservation' do
      reservation = build :reservation, starts_at: 16.minutes.ago
      reservation.should have(1).error_on(:starts_at)
      reservation.starts_at = 10.minutes.ago
      reservation.should have(:no).errors_on(:starts_at)
    end

    it 'doesnt validate start time not being in the past when updating a reservation' do
      reservation = create :reservation, starts_at: Time.current
      reservation.starts_at = 16.minutes.ago
      reservation.should have(:no).errors_on(:starts_at)
    end

    it 'validates the end time is at least 30 minutes after start time' do
      reservation = build :reservation, starts_at: Time.current, ends_at: 29.minutes.from_now
      reservation.should have(1).error_on(:ends_at)
      reservation.errors.full_messages.should include 'Ends at needs to be at least 30 minutes after start time'

      reservation.ends_at = 30.minutes.from_now
      reservation.should have(:no).errors_on(:ends_at)
    end

    context 'allowed maps' do
      before do
        allow(MapUpload).to receive(:available_maps).and_return(%w[cp_badlands mvm_coaltown])
      end
      it 'validates a mvm map was not picked as the first map' do
        reservation = build :reservation
        reservation.first_map = 'mvm_coaltown'
        reservation.should have(1).error_on(:first_map)
        reservation.first_map = 'cp_badlands'
        reservation.should have(:no).errors_on(:first_map)
      end

      it 'validates the map exists' do
        reservation = build :reservation
        reservation.first_map = 'cp_goodlands'
        reservation.should have(1).error_on(:first_map)
      end
    end

    it 'validates the server is active' do
      reservation = build :reservation
      reservation.server = create :server, active: false
      reservation.should have(1).errors_on(:server_id)
    end

    it 'allows plugins for non donators' do
      reservation = build :reservation
      reservation.enable_plugins = true
      reservation.should have(:no).errors_on(:enable_plugins)
    end

    context 'for non-donators' do
      it 'has an initial duration of no more than 2 hours' do
        reservation = build :reservation, starts_at: Time.current, ends_at: 121.minutes.from_now
        reservation.should have(1).error_on(:ends_at)
        reservation.errors.full_messages.should include 'Ends at maximum reservation time is 2 hours'

        reservation.ends_at = reservation.starts_at + 2.hours
        reservation.should have(:no).errors_on(:ends_at)
      end

      it 'gets extended with 20 minutes at a time' do
        reservation = build :reservation, starts_at: Time.current, ends_at: 31.minutes.from_now
        reservation.user.stub(donator?: false)
        old_ends_at = reservation.ends_at
        reservation.stub(active?: true)

        reservation.extend!

        reservation.ends_at.to_i.should == (old_ends_at + 20.minutes).to_i
      end

      it "doesn't allow multiple future reservations" do
        user = create :user
        user.stub(donator?: false)

        now_reservation           = create :reservation, starts_at: 5.minutes.ago,       ends_at: 1.hour.from_now,    user: user
        first_future_reservation  = create :reservation, starts_at: 90.minutes.from_now, ends_at: 2.hours.from_now,   user: user
        second_future_reservation = build  :reservation, starts_at: 12.hours.from_now,   ends_at: 13.hours.from_now,  user: user

        second_future_reservation.should_not be_valid
        second_future_reservation.should have_at_least(1).error_on(:starts_at)

        now_reservation.starts_at = 12.hours.from_now
        now_reservation.ends_at   = 13.hours.from_now
        now_reservation.should_not be_valid
        now_reservation.should have_at_least(1).error_on(:starts_at)
      end

      it 'does allow editing of a future reservation' do
        user = create :user
        user.stub(donator?: false)

        future_reservation = create :reservation, starts_at: 20.minutes.from_now, ends_at: 1.hour.from_now, user: user

        future_reservation.starts_at = 90.minutes.from_now
        future_reservation.ends_at   = 2.hours.from_now
        future_reservation.should be_valid
      end
    end

    context 'for donators' do
      let(:user) { create(:user) }

      before do
        user.stub(donator?: true)
      end

      it 'has an initial duration of no more than 10 hours' do
        reservation = build :reservation, starts_at: Time.current, ends_at: 601.minutes.from_now, user: user
        reservation.should have(1).error_on(:ends_at)
        reservation.errors.full_messages.should include 'Ends at maximum reservation time is 10 hours'

        reservation.ends_at = reservation.starts_at + 10.hours
        reservation.should have(:no).errors_on(:ends_at)
      end

      it 'gets extended with 1 hour at a time' do
        reservation = build :reservation, starts_at: Time.current, ends_at: 31.minutes.from_now, user: user
        reservation.stub(active?: true)
        old_ends_at = reservation.ends_at

        reservation.extend!

        reservation.ends_at.to_i.should == (old_ends_at + 1.hour).to_i
      end

      it 'allows multiple future reservations' do
        user = create :user
        user.stub(donator?: true)
        second_server = create :server
        _first_future_reservation = create :reservation, starts_at: 10.hours.from_now, ends_at: 11.hours.from_now, user: user
        second_future_reservation = build :reservation, starts_at: 12.hours.from_now, ends_at: 13.hours.from_now, user: user, server: second_server

        second_future_reservation.should be_valid
      end
    end

    context "cloud server concurrency" do
      let(:user) { create(:user) }

      it "does not allow a second cloud reservation when one is active" do
        existing_cloud = create(:cloud_server, cloud_status: "ready")
        create(:reservation, user: user, server: existing_cloud, ended: false)

        new_cloud = create(:cloud_server, cloud_status: "provisioning")
        second = build(:reservation, user: user, server: new_cloud)

        expect(second).not_to be_valid
        expect(second.errors[:server]).to include("you already have an active cloud server")
      end

      it "allows a cloud reservation when the previous one is destroyed" do
        old_cloud = create(:cloud_server, cloud_status: "destroyed")
        create(:reservation, user: user, server: old_cloud, ended: true)

        new_cloud = create(:cloud_server, cloud_status: "provisioning")
        second = build(:reservation, user: user, server: new_cloud)
        second.valid?

        expect(second.errors[:server]).to be_empty
      end

      it "allows a non-cloud reservation when a cloud reservation is active" do
        existing_cloud = create(:cloud_server, cloud_status: "ready")
        create(:reservation, user: user, server: existing_cloud, ended: false)

        regular_server = create(:server)
        regular = build(:reservation, user: user, server: regular_server, starts_at: 2.hours.from_now, ends_at: 3.hours.from_now)
        regular.valid?

        expect(regular.errors[:server]).to be_empty
      end
    end

    it "validates you don't collide with another reservation of yourself" do
      user = create(:user)
      create :reservation, user: user, starts_at: Time.current, ends_at: 119.minutes.from_now
      reservation = build :reservation, user: user, starts_at: 90.minutes.from_now, ends_at: 121.minutes.from_now

      reservation.should have_at_least(1).error_on(:starts_at)
      reservation.should have(1).error_on(:ends_at)

      reservation.errors.full_messages.should include 'Starts at you already have a reservation in this timeframe'
      reservation.errors.full_messages.should include 'Ends at you already have a reservation in this timeframe'
    end

    it 'allows extending a reservation past 3 hours' do
      starts = Time.current
      reservation = build :reservation, starts_at: starts, ends_at: (starts + 181.minutes)

      reservation.extending = false
      reservation.should have(1).error_on(:ends_at)

      reservation.extending = true
      reservation.should have(:no).errors_on(:ends_at)
    end

    context 'enable_demos_tf and enable_plugins' do
      it 'automatically enables plugins when demos.tf is enabled' do
        reservation = build :reservation, enable_demos_tf: true, enable_plugins: false
        reservation.valid?
        reservation.enable_plugins.should be true
      end

      it 'allows plugins to be enabled without demos.tf' do
        reservation = build :reservation, enable_demos_tf: false, enable_plugins: true
        reservation.valid?
        reservation.enable_plugins.should be true
        reservation.enable_demos_tf.should be false
      end

      it 'allows both to be disabled' do
        reservation = build :reservation, enable_demos_tf: false, enable_plugins: false
        reservation.valid?
        reservation.enable_plugins.should be false
        reservation.enable_demos_tf.should be false
      end
    end
  end

  context "connect urls" do
    before do
      Resolv.stub(:getaddress).and_return('176.9.138.143')
    end

    describe '#server_connect_url' do
      it 'returns a steam connect url for the server' do
        subject.stub(:server).and_return(Server.new(ip: 'fakkelbrigade.eu', port: '27015'))
        subject.stub(:password).and_return('foo')
        subject.server_connect_url.should eql 'steam://connect/176.9.138.143:27015/foo'
      end
    end

    describe '#stv_connect_url' do
      it 'returns a steam connect url for the STV' do
        subject.stub(:server).and_return(Server.new(ip: 'fakkelbrigade.eu', port: '27015', tv_port: '27025'))
        subject.stub(:tv_password).and_return('bar')
        subject.stv_connect_url.should eql 'steam://connect/176.9.138.143:27025/bar'
      end
    end

    describe '#connect_string' do
      it 'returns a console connect string' do
        subject.stub(:server).and_return(Server.new(ip: 'fakkelbrigade.eu', port: '27015'))
        subject.stub(:password).and_return('foo')
        subject.connect_string.should eql 'connect fakkelbrigade.eu:27015; password "foo"'
      end
    end
  end

  context 'connect urls must be numeric while connect strings stay friendly' do
    let(:server) do
      s = create(:server, ip: 'fakkelbrigade.eu', port: '27015', tv_port: '27020')
      s.update_column(:resolved_ip, '176.9.138.143')
      s
    end

    it 'uses the hostname in the console connect string' do
      reservation = create(:reservation, server: server, password: 'foo')

      expect(reservation.connect_string).to eq('connect fakkelbrigade.eu:27015; password "foo"')
    end

    it 'uses the numeric ip in the steam join url' do
      reservation = create(:reservation, server: server, password: 'foo')

      expect(reservation.server_connect_url).to eq('steam://connect/176.9.138.143:27015/foo')
    end

    it 'uses the numeric ip in the steam STV url' do
      reservation = create(:reservation, server: server, tv_password: 'bar')

      expect(reservation.stv_connect_url).to eq('steam://connect/176.9.138.143:27020/bar')
    end

    it "prefers this reservation's sdr address over the server's last known one" do
      server.update!(sdr: true)
      server.update_columns(last_sdr_ip: '169.254.0.1', last_sdr_port: 1111, last_sdr_tv_port: 1112)
      reservation = create(:reservation, server: server, password: 'foo')
      reservation.update_columns(sdr_ip: '169.254.9.9', sdr_port: 4656, sdr_tv_port: 4657)

      expect(reservation.server_connect_url).to eq('steam://connect/169.254.9.9:4656/foo')
    end

    it 'falls back to the server sdr address when the reservation has none yet' do
      server.update!(sdr: true)
      server.update_columns(last_sdr_ip: '169.254.0.1', last_sdr_port: 1111, last_sdr_tv_port: 1112)
      reservation = create(:reservation, server: server, password: 'foo')

      expect(reservation.server_connect_url).to eq('steam://connect/169.254.0.1:1111/foo')
    end
  end

  context 'overlap protection in the database' do
    let(:existing) { create(:reservation, starts_at: 1.hour.from_now, ends_at: 3.hours.from_now) }

    it 'refuses an overlapping reservation on the same server even without validations' do
      overlapping = build(:reservation, user: create(:user), server: existing.server,
                                        starts_at: existing.starts_at + 1.minute, ends_at: existing.ends_at + 1.minute)

      expect { overlapping.save!(validate: false) }.to raise_error(ActiveRecord::ExclusionViolation)
    end

    it 'allows a reservation that starts exactly when another ends' do
      following = build(:reservation, user: create(:user), server: existing.server,
                                      starts_at: existing.ends_at, ends_at: existing.ends_at + 2.hours)

      expect { following.save!(validate: false) }.not_to raise_error
    end

    it 'ignores ended reservations' do
      existing.update_columns(ended: true)
      overlapping = build(:reservation, user: create(:user), server: existing.server,
                                        starts_at: existing.starts_at + 1.minute, ends_at: existing.ends_at + 1.minute)

      expect { overlapping.save!(validate: false) }.not_to raise_error
    end

    it 'returns false from extend! instead of raising when the extension is blocked' do
      reservation = create(:reservation, starts_at: 5.minutes.ago, ends_at: 30.minutes.from_now, provisioned: true)
      create(:reservation, user: create(:user), server: reservation.server,
                           starts_at: reservation.ends_at + 1.minute, ends_at: reservation.ends_at + 2.hours)
      # The app-level check is what normally stops this; here it lets the
      # extension through and the database is the only thing left.
      allow_any_instance_of(Reservations::ServerIsAvailableValidator).to receive(:validate)

      expect(reservation.extend!).to be(false)
      expect(reservation.reload.ends_at).to be_within(1.second).of(30.minutes.from_now)
    end
  end

  context 'finding collisions' do
    describe 'collision memoization reset on validation' do
      it 'forces collision checks to re-query so a reservation committed after the first check is detected' do
        server = create(:server)
        collider = build(:reservation, user: create(:user), server: server, starts_at: Time.current, ends_at: 1.hour.from_now)

        # First check sees no collision and memoizes the empty result.
        expect(collider.collides_with_other_users_reservation?).to be(false)

        # A competitor books the same server in the same window.
        create(:reservation, user: create(:user), server: server, starts_at: Time.current, ends_at: 1.hour.from_now)

        # The stale memo still reports no collision until a validation runs.
        expect(collider.collides_with_other_users_reservation?).to be(false)

        # before_validation resets the memo, so the next check re-queries and
        # detects the collision the competitor committed.
        collider.valid?
        expect(collider.collides_with_other_users_reservation?).to be(true)
      end

      it 'detects a reservation another request committed even with a warm query cache' do
        server = create(:server)
        collider = build(:reservation, user: create(:user), server: server, starts_at: Time.current, ends_at: 1.hour.from_now)

        ActiveRecord::Base.cache do
          expect(collider.collides_with_other_users_reservation?).to be(false)

          ActiveRecord::Base.uncached(dirties: false) do
            create(:reservation, user: create(:user), server: server, starts_at: Time.current, ends_at: 1.hour.from_now)
          end

          collider.valid?
          expect(collider.collides_with_other_users_reservation?).to be(true)
        end
      end
    end

    describe '#collides?' do
      it 'collides if there are any colliding reservations' do
        subject.stub(colliding_reservations: [ 'foo' ])
        expect(subject.collides?).to eql(true)
      end
    end

    describe '#colliding_reservations' do
      it "returns a unique array of collisions with own reservations and other user's reservations" do
        subject.stub(own_colliding_reservations: %w[foo bar])
        subject.stub(other_users_colliding_reservations: %w[foo bar baz])
        subject.colliding_reservations.should eql %w[foo bar baz]
      end
    end

    describe '#own_colliding_reservations' do
      it 'finds colliding reservations from its user' do
        user = create(:user)
        reservation = create(:reservation, user: user, starts_at: Time.current, ends_at: 1.hour.from_now)
        front_overlap = build(:reservation, user: user, starts_at: 10.minutes.ago, ends_at: 50.minutes.from_now)
        internal = build(:reservation, user: user, starts_at: 10.minutes.from_now, ends_at: 50.minutes.from_now)
        rear_overlap = build(:reservation,   user: user, starts_at: 55.minutes.from_now, ends_at: 2.hours.from_now)
        complete_overlap = build(:reservation, user: user, starts_at: 10.minutes.ago, ends_at: 2.hours.from_now)

        front_overlap.own_colliding_reservations.should eql [ reservation ]
        rear_overlap.own_colliding_reservations.should eql [ reservation ]
        complete_overlap.own_colliding_reservations.should eql [ reservation ]
        internal.own_colliding_reservations.should eql [ reservation ]
      end
    end

    describe '#collides_with_own_reservation_on_same_server?' do
      it 'collides when user already has a reservation for that server in that timeframe' do
        user = create(:user)
        reservation = create(:reservation, user: user, starts_at: Time.current, ends_at: 1.hour.from_now)
        colliding = build(:reservation, server: reservation.server, user: user, starts_at: 10.minutes.from_now, ends_at: 50.minutes.from_now)
        just_after = build(:reservation, server: reservation.server, user: user, starts_at: reservation.ends_at + 1.second, ends_at: 2.hours.from_now)

        expect(colliding.collides_with_own_reservation_on_same_server?).to eql(true)
        expect(just_after.collides_with_own_reservation_on_same_server?).to eql(false)
      end
    end

    describe '#collides_with_own_reservations?' do
      it 'collides with own reservations if there are any' do
        subject.stub(own_colliding_reservations: [ 'foo' ])
        expect(subject.collides_with_own_reservation?).to eql(true)
      end
    end

    describe '#other_users_colliding_reservations' do
      it 'finds colliding reservations from its server' do
        server = create(:server)
        reservation = create(:reservation, server: server, starts_at: Time.current, ends_at: 1.hour.from_now)
        front_overlap = build(:reservation, server: server, starts_at: 10.minutes.ago, ends_at: 50.minutes.from_now)
        internal = build(:reservation, server: server, starts_at: 10.minutes.from_now, ends_at: 50.minutes.from_now)
        rear_overlap = build(:reservation, server: server, starts_at: 55.minutes.from_now, ends_at: 2.hours.from_now)
        complete_overlap = build(:reservation, server: server, starts_at: 10.minutes.ago, ends_at: 2.hours.from_now)

        front_overlap.other_users_colliding_reservations.should eql [ reservation ]
        rear_overlap.other_users_colliding_reservations.should eql [ reservation ]
        complete_overlap.other_users_colliding_reservations.should eql [ reservation ]
        internal.other_users_colliding_reservations.should eql [ reservation ]
      end
    end

    describe '#collides_with_other_users_reservations?' do
      it 'collides with other users reservations if there are any' do
        subject.stub(other_users_colliding_reservations: [ 'foo' ])
        expect(subject.collides_with_other_users_reservation?).to eql(true)
      end
    end

    describe '#inactive_too_long?' do
      context 'for admins' do
        before do
          subject.stub(:user).and_return(mock_model(User, admin?: true, donator?: true))
        end

        it 'has been inactive too long when the inactive_minute_counter reaches 240' do
          subject.inactive_minute_counter = 239
          subject.should_not be_inactive_too_long

          subject.inactive_minute_counter = 240
          subject.should be_inactive_too_long

          subject.inactive_minute_counter = 241
          subject.should be_inactive_too_long
        end
      end

      context 'for donators' do
        before do
          subject.stub(:user).and_return(mock_model(User, donator?: true, admin?: false))
        end

        it 'has been inactive too long when the inactive_minute_counter reaches 240' do
          subject.inactive_minute_counter = 239
          subject.should_not be_inactive_too_long

          subject.inactive_minute_counter = 240
          subject.should be_inactive_too_long

          subject.inactive_minute_counter = 241
          subject.should be_inactive_too_long
        end
      end

      context 'for non-donators' do
        before do
          subject.stub(:user).and_return(mock_model(User, donator?: false, admin?: false))
        end

        it 'has been inactive too long when the inactive_minute_counter reaches 45' do
          subject.inactive_minute_counter = 44
          subject.should_not be_inactive_too_long

          subject.inactive_minute_counter = 45
          subject.should be_inactive_too_long

          subject.inactive_minute_counter = 46
          subject.should be_inactive_too_long
        end
      end
    end
  end

  describe '#just_started?' do
    it 'is just started if it started within the last minute' do
      subject.stub(starts_at: 59.seconds.ago)
      subject.should be_just_started

      subject.stub(starts_at: 61.seconds.ago)
      subject.should_not be_just_started
    end
  end

  describe '#schedulable?' do
    it "is schedulable when it wasn't saved yet" do
      subject.stub(persisted?: false)
      subject.should be_schedulable
    end

    it 'is schedulable when it was saved but not active yet or in the past' do
      subject.stub(persisted?: true,
                   active?: false,
                   past?: false)
      subject.should be_schedulable

      subject.stub(persisted?: true,
                   active?: true,
                   past?: false)
      subject.should_not be_schedulable

      subject.stub(persisted?: true,
                   active?: false,
                   past?: true)
      subject.should_not be_schedulable
    end
  end

  describe '#nearly_over?' do
    it "is nearly over when there's less than 10 minutes left" do
      subject.stub(ends_at: 11.minutes.from_now)
      subject.should_not be_nearly_over

      subject.stub(ends_at: 9.minutes.from_now)
      subject.should be_nearly_over
    end
  end

  describe '#warn_nearly_over' do
    it 'should send a message to the server warning the reservation is nearly over' do
      server = double
      subject.stub(time_left: 1.minute)
      subject.stub(server: server)

      message = 'This reservation will end in less than 1 minute, if this server is not yet booked by someone else, you can say !extend for more time'
      server.should_receive(:rcon_say).with(message)
      server.should_receive(:rcon_disconnect)
      subject.warn_nearly_over
    end
  end

  describe '#reusable_attributes' do
    it 'returns the attributes and values of those attributes that a new reservation can be based on' do
      subject.starts_at = Time.new(2014, 1, 1)
      subject.password = 'the_password'

      subject.reusable_attributes.should include 'password' => 'the_password'
      subject.reusable_attributes.should_not include 'starts_at' => subject.starts_at
    end
  end

  describe '#custom_whitelist_content' do
    it 'should return the text of the custom whitelist do' do
      custom_whitelist_id = 1337
      subject.stub(custom_whitelist_id: 1337)
      whitelist_tf = mock_model(WhitelistTf, content: 'whitelist content')
      WhitelistTf.should_receive(:find_by).with(tf_whitelist_id: custom_whitelist_id).and_return(whitelist_tf)
      subject.custom_whitelist_content.should == 'whitelist content'
    end
  end

  it 'validates format of custom_whitelist_id', :vcr do
    server = create(:server)
    reservation = build(:reservation, server_id: server.id)
    reservation.custom_whitelist_id = 10
    expect(reservation).to be_valid

    reservation.custom_whitelist_id = '~/foobarwidget'
    expect(reservation).to_not be_valid
  end

  describe '#lobby?' do
    it "checks the server's tags for TF2Center" do
      server = double
      tags_line = '"\"sv_tags\" = \"TF2Center,cp,increased_maxplayers,nocrits,nodmgspread\" ( def. \"\" )\n notify\n - Server tags. Used to provide extra information to clients when they\'re browsing for servers. Separate tags with a comma."'
      server.should_receive('rcon_exec').with('sv_tags').and_return(tags_line)
      subject.stub(server: server)

      subject.should be_lobby
    end
  end

  describe '#provision_estimate' do
    it 'returns nil when reservation has not started yet' do
      cloud_server = create(:cloud_server, cloud_created_at: 1.minute.ago, cloud_status: 'provisioning')
      reservation = build(:reservation, server: cloud_server, provisioned: false, starts_at: 5.minutes.from_now)
      expect(reservation.provision_estimate).to be_nil
    end

    it 'returns nil when reservation has ended' do
      reservation = build(:reservation, ends_at: 1.minute.ago)
      expect(reservation.provision_estimate).to be_nil
    end

    context 'cloud servers' do
      it 'returns nil when cloud_created_at is not set and not provisioned' do
        cloud_server = create(:cloud_server, cloud_created_at: nil, cloud_status: 'provisioning')
        reservation = build(:reservation, server: cloud_server, provisioned: false)
        expect(reservation.provision_estimate).to be_nil
      end

      it 'returns completed when already provisioned' do
        cloud_server = create(:cloud_server, cloud_status: 'ready')
        reservation = build(:reservation, server: cloud_server, provisioned: true)
        result = reservation.provision_estimate
        expect(result[:completed]).to be true
        expect(result[:phases]).to be_an(Array)
      end

      it 'returns nil when cloud_status is destroyed' do
        cloud_server = create(:cloud_server, cloud_status: 'destroyed')
        reservation = build(:reservation, server: cloud_server, provisioned: false)
        expect(reservation.provision_estimate).to be_nil
      end

      it 'returns phases, current_phase and phase_started_at when provisioning' do
        cloud_created = 2.minutes.ago
        cloud_server = create(:cloud_server, cloud_created_at: cloud_created, cloud_status: 'provisioning')
        reservation = build(:reservation, server: cloud_server, provisioned: false)

        result = reservation.provision_estimate
        expect(result).to be_a(Hash)
        expect(result[:phases]).to be_an(Array)
        expect(result[:phases].length).to eq(5)
        expect(result[:current_phase]).to eq("creating_vm")
        expect(result[:phase_started_at]).to be_within(1.second).of(cloud_created)
      end

      it 'returns booting phase when cloud_vm_running_at is set' do
        cloud_created = 2.minutes.ago
        vm_running = 1.minute.ago
        cloud_server = create(:cloud_server, cloud_created_at: cloud_created, cloud_vm_running_at: vm_running, cloud_status: 'provisioning')
        reservation = build(:reservation, server: cloud_server, provisioned: false)

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("booting")
        expect(result[:phase_started_at]).to be_within(1.second).of(vm_running)
      end

      it 'returns configuring phase when cloud_ssh_ready_at is set' do
        cloud_created = 3.minutes.ago
        vm_running = 2.minutes.ago
        ssh_ready = 1.minute.ago
        cloud_server = create(:cloud_server, cloud_created_at: cloud_created, cloud_vm_running_at: vm_running, cloud_ssh_ready_at: ssh_ready, cloud_status: 'provisioning')
        reservation = build(:reservation, server: cloud_server, provisioned: false)

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("configuring")
        expect(result[:phase_started_at]).to be_within(1.second).of(ssh_ready)
      end
    end

    context 'normal servers' do
      let(:reservation) { create(:reservation, ready_at: nil) }

      it 'returns completed when ready_at is set' do
        reservation.update_column(:ready_at, Time.current)
        reservation.status_update("Starting")
        result = reservation.provision_estimate
        expect(result[:completed]).to be true
        expect(result[:phases]).to eq(ServerReservationEstimator::FAST_START_PHASES)
      end

      it 'returns sending_configs phase during config upload' do
        reservation.status_update("Sending reservation config files")

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("sending_configs")
        expect(result[:phases]).to eq(ServerReservationEstimator::FAST_START_PHASES)
      end

      it 'returns changing_map phase during fast start' do
        reservation.status_update("Attempting fast start")

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("changing_map")
      end

      it 'returns waiting_for_server phase after fast start attempted' do
        reservation.status_update("Fast start attempted, waiting to boot")

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("waiting_for_server")
      end

      it 'returns waiting_for_start phase after server restarted' do
        reservation.status_update("Restarted server, waiting to boot")

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("waiting_for_start")
        expect(result[:phases]).to eq(ServerReservationEstimator::RESTART_PHASES)
      end

      it 'uses restart phases when server is outdated' do
        reservation.status_update("Server outdated, restarting server to update")

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("restarting")
        expect(result[:phases]).to eq(ServerReservationEstimator::RESTART_PHASES)
      end

      it 'uses restart phases when fast start failed' do
        reservation.status_update("Sending reservation config files")
        reservation.status_update("Fast start failed, starting server normally")

        result = reservation.provision_estimate
        expect(result[:current_phase]).to eq("restarting")
        expect(result[:phases]).to eq(ServerReservationEstimator::RESTART_PHASES)
      end
    end
  end

  describe '#ready_at' do
    it 'is settable' do
      reservation = create(:reservation)
      now = Time.current
      reservation.update!(ready_at: now)
      expect(reservation.reload.ready_at).to be_within(1.second).of(now)
    end
  end

  describe '#cleanup_previous_cloud_server' do
    it 'enqueues CloudServerDestroyWorker when server_id changes away from a cloud server' do
      cloud_server = create(:cloud_server, cloud_status: "provisioning")
      regular_server = create(:server)
      reservation = create(:reservation, server: cloud_server)

      expect(CloudServerDestroyWorker).to receive(:perform_async).with(cloud_server.id)

      reservation.update!(server: regular_server)
    end

    it 'skips if previous cloud server is already destroyed' do
      cloud_server = create(:cloud_server, cloud_status: "destroyed")
      regular_server = create(:server)
      reservation = create(:reservation, server: cloud_server)

      expect(CloudServerDestroyWorker).not_to receive(:perform_async)

      reservation.update!(server: regular_server)
    end

    it 'skips when changing between non-cloud servers' do
      server1 = create(:server)
      server2 = create(:server)
      reservation = create(:reservation, server: server1)

      expect(CloudServerDestroyWorker).not_to receive(:perform_async)

      reservation.update!(server: server2)
    end
  end

  describe '#cleanup_cloud_server' do
    it 'enqueues CloudServerDestroyWorker on destroy for cloud servers' do
      cloud_server = create(:cloud_server, cloud_status: "provisioning")
      reservation = create(:reservation, server: cloud_server)

      expect(CloudServerDestroyWorker).to receive(:perform_async).with(cloud_server.id)

      reservation.destroy
    end

    it 'skips if cloud server is already destroyed' do
      cloud_server = create(:cloud_server, cloud_status: "destroyed")
      reservation = create(:reservation, server: cloud_server)

      expect(CloudServerDestroyWorker).not_to receive(:perform_async)

      reservation.destroy
    end

    it 'skips for non-cloud servers' do
      reservation = create(:reservation)

      expect(CloudServerDestroyWorker).not_to receive(:perform_async)

      reservation.destroy
    end
  end

  describe 'site wide feature flags' do
    it 'forces plugins on when the site always enables them' do
      allow(SiteSetting).to receive(:always_enable_plugins?).and_return(true)

      reservation = create(:reservation, enable_plugins: false)

      expect(reservation.enable_plugins?).to be true
    end

    it 'forces demos.tf on when the site always enables it' do
      allow(SiteSetting).to receive(:always_enable_demos_tf?).and_return(true)

      reservation = create(:reservation, enable_demos_tf: false)

      expect(reservation.enable_demos_tf?).to be true
    end

    it "leaves the user's choice alone when the flags are off" do
      allow(SiteSetting).to receive(:always_enable_plugins?).and_return(false)
      allow(SiteSetting).to receive(:always_enable_demos_tf?).and_return(false)

      reservation = create(:reservation, enable_plugins: false, enable_demos_tf: false)

      expect(reservation.enable_plugins?).to be false
      expect(reservation.enable_demos_tf?).to be false
    end
  end

  describe '#change_password!' do
    let(:reservation) { create(:reservation, password: 'oldpass') }
    let(:server) { reservation.server }

    before do
      allow(reservation).to receive(:server).and_return(server)
      allow(server).to receive(:update_configuration)
      allow(server).to receive(:rcon_exec)
    end

    it 'saves the password, rewrites the config a map change executes, and sets it on the server' do
      expect(server).to receive(:update_configuration).with(reservation).ordered
      expect(server).to receive(:rcon_exec).with('sv_password "scrim pass"').ordered

      expect(reservation.change_password!('scrim pass')).to be true
      expect(reservation.reload.password).to eq('scrim pass')
      expect(server.send(:config_file_writer).generate_config_file(reservation, 'reservation.cfg')).to include('sv_password "scrim pass"')
    end

    it 'leaves a locked server alone' do
      reservation.update_columns(locked_at: Time.current, original_password: 'oldpass', password: 'lockpass')

      expect(reservation.change_password!('scrim')).to be false
      expect(reservation.reload.password).to eq('lockpass')
      expect(server).not_to have_received(:rcon_exec)
    end

    it 'refuses a password that is empty, too long, or could end the quoted value or the command' do
      [ '', ' ', 'a' * 65, 'a";quit', 'a;quit', 'a\\', "a\nquit" ].each do |bad|
        expect(reservation.change_password!(bad)).to be false
      end
      expect(reservation.reload.password).to eq('oldpass')
      expect(server).not_to have_received(:rcon_exec)
    end
  end

  describe '#whitelist_ip' do
    subject { build(:reservation) }
    it "first returns the user's web IP if it's IPv4" do
      create(:reservation_player, steam_uid: subject.user.uid, ip: '10.0.0.1')
      subject.user = build(:user, current_sign_in_ip: '127.0.0.1')
      expect(subject.whitelist_ip).to eql('127.0.0.1')
    end
    it "secondly returns the user's most recent game IP" do
      subject.user = create(:user, current_sign_in_ip: nil)
      create(:reservation_player, steam_uid: subject.user.uid, ip: '10.0.0.1')
      expect(subject.whitelist_ip).to eql('10.0.0.1')
    end
    it "falls back to the site's hosting IP" do
      subject.user = create(:user, current_sign_in_ip: '2a00:23c4:3cfd:c00:000:1b84:6fb8:bf21')
      expect(subject.whitelist_ip).to eql("direct.#{SITE_HOST}")
    end
  end
end
