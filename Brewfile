# What a Mac needs besides the tools in mise.toml: `brew bundle`. Homebrew is
# optional, install these however you like. `mise doctor project` checks them.
brew "mise"
brew "postgresql@18"
brew "redis"
# Native libraries the gems build and run against.
brew "libpq"
brew "libyaml"
brew "vips"
# The host scripts are written for Debian, and their specs run them with these
# instead of macOS's bash 3.2 and BSD tools. See spec/support/host_helper_runner.rb.
brew "bash"
brew "coreutils"
brew "findutils"
brew "gnu-sed"
