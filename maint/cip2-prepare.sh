#!/bin/bash
# Prepares a CIP2 environment for the prereqs. Run it before the tests:
#
#   upt cip2 exec --perl 5.44 -- bash maint/cip2-prepare.sh
#   upt cip2 test --perl 5.44
#
# It installs the newest stable Go, Rust and Zig, and a newer jq, as Debian's are
# too old for some of the prereqs, or missing. They go in the home directory, with links in
# ~/perl5/bin, which is in the PATH of the environment. It also has Alien::Build
# use a mirror of ftp.gnu.org, which is often slow or unreachable.
set -euo pipefail

getgo_url=https://github.com/plicease/go-getgo/releases/download/0.0.0/getgo-linux-amd64
getgo_sha256=98bc41cc0ef11d1995f839d12e63e86433cc47800ffa13e6b85b18c4067a176e
jq_url=https://github.com/jqlang/jq/releases/download/jq-1.8.2/jq-linux-amd64
jq_sha256=b1c22172dd303f3be49e935aa56aa48a8b7a46e0bc838b4997d3bb451495870f

if [ ! -e /.dockerenv ] || [ "$HOME" != /home/cip ]; then
  echo "this is only for use in a CIP2 environment" >&2
  exit 1
fi

bin=$HOME/perl5/bin
mkdir -p "$bin"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fetch() { curl -sSfL --retry 5 --retry-all-errors "$@"; }

mkdir -p "$HOME/.alienbuild"
cat > "$HOME/.alienbuild/rc.pl" <<'RC'
push @Alien::Build::rc::POSTLOAD, sub {
  my($meta) = @_;
  my $start = $meta->prop->{start_url};
  return unless defined $start && $start =~ m{^https?://ftp\.gnu\.org/gnu/};
  $meta->around_hook(fetch => sub {
    my($orig, $build, $url, @options) = @_;
    $url = $start unless defined $url;
    $url =~ s{^https?://ftp\.gnu\.org/gnu/}{https://mirrors.kernel.org/gnu/};
    $orig->($build, $url, @options);
  });
};
1;
RC

# Go
fetch -o "$tmp/getgo" "$getgo_url"
echo "$getgo_sha256  $tmp/getgo" | sha256sum --check --quiet
chmod +x "$tmp/getgo"
"$tmp/getgo" > "$tmp/getgo.log" || { tail "$tmp/getgo.log" >&2; exit 1; }
ln -sf "$HOME"/opt/go/.path/bin/* "$bin/"

# Rust
fetch -o "$tmp/rustup-init.sh" https://sh.rustup.rs
sh "$tmp/rustup-init.sh" -y --quiet --no-modify-path --profile minimal \
  --component rustfmt --default-toolchain stable
ln -sf "$HOME"/.cargo/bin/* "$bin/"

# Zig
fetch -o "$tmp/zig.json" https://ziglang.org/download/index.json
read -r url sha256 < <(perl -MJSON::PP -0777 -ne '
  my $index = decode_json $_;
  my @v = sort { $b->[1] <=> $a->[1] || $b->[2] <=> $a->[2] || $b->[3] <=> $a->[3] }
          map { /^((\d+)\.(\d+)\.(\d+))$/ ? [$1,$2,$3,$4] : () } keys %$index;
  my $zig = $index->{$v[0][0]}{"x86_64-linux"};
  print "$zig->{tarball} $zig->{shasum}\n";
' "$tmp/zig.json")
fetch -o "$tmp/zig.tar.xz" "$url"
echo "$sha256  $tmp/zig.tar.xz" | sha256sum --check --quiet
rm -rf "$HOME/opt/zig"
mkdir -p "$HOME/opt/zig"
tar -xJf "$tmp/zig.tar.xz" -C "$HOME/opt/zig" --strip-components 1
ln -sf "$HOME/opt/zig/zig" "$bin/zig"

# jq
fetch -o "$tmp/jq" "$jq_url"
echo "$jq_sha256  $tmp/jq" | sha256sum --check --quiet
install -m 755 "$tmp/jq" "$bin/jq"

# The Module::Build that comes with Perl 5.10.0 ignores PERL_MB_OPT, so it would
# install modules where this user cannot write.
upt cpan install --no-test Module::Build

go version
rustc --version
cargo --version
echo "zig $(zig version)"
jq --version
