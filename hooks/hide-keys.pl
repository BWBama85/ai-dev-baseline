#!/usr/bin/perl
# Claude Code hook on what Bash, Read and Grep return: puts a mark in place of each key in it, before
# the session sees it. After a call that failed Claude Code takes no other text, so there the session
# gets a note that a key was shown, and under which name.
#
# A key is known by one of two things, and any other stays visible:
#   - its beginning, one of those in @beginnings, or the first line of a private key;
#   - the name before it, which has key, token, secret or the like in it, and a value that looks like
#     chance and not like words, or that is cut off before its end.
# Where the command shows no file, a value with such a name need not look like chance. Of a file less
# is hidden, because a session edits files with what it saw there.
#
# A long output is stored whole beside the session's log, and that copy is cleaned as well.
#
# `git config --global baseline.hideKeys false` turns it off for this machine. A project's own setting
# is not read.
#
# It exits 0 on every path. Whatever goes wrong, the output is shown as it was, and one line in
# ~/.local/state/baseline/hide-keys.log says so in this program's own words: another program's message
# can quote what it was given.

use strict;
use warnings;

my $STATE = ($ENV{HOME} // '') . '/.local/state/baseline';
my $PATIENCE = 4;                    # seconds; Claude Code ends a hook after five
my $STORED_MAX = 8 * 1024 * 1024;   # bytes; a larger stored output is not cleaned

# The beginning, what can follow it, and how much of that a whole key has at least.
my @beginnings = (
    ['sk-', 'A-Za-z0-9_-', 17],
    ['glpat-', 'A-Za-z0-9_-', 20],
    (map { [$_, 'A-Za-z0-9-', 20] } 'xoxa-', 'xoxb-', 'xoxp-', 'xoxe-', 'xapp-'),
    (map { [$_, 'A-Za-z0-9', 16] } 'sk_live_', 'sk_test_', 'rk_live_', 'rk_test_', 'whsec_'),
    (map { [$_, 'A-Za-z0-9', 30] } 'ghp_', 'gho_', 'ghu_', 'ghs_', 'ghr_', 'npm_', 'shpat_', 'hf_'),
    ['AIza', 'A-Za-z0-9_-', 30],
    ['github_pat_', 'A-Za-z0-9_', 40],
    ['SG.', 'A-Za-z0-9_.-', 40],
    ['AGE-SECRET-KEY-', 'A-Z0-9', 40],
);
# In a quoted text the n of a line's end can stand right before one.
my $BEFORE = qr/(?<![A-Za-z0-9_])|(?<=\\[nrt])/;
my @whole = map { qr/\Q$_->[0]\E[$_->[1]]{$_->[2],}/ } @beginnings;
my @whole_or_cut_off = map { qr/(?:$BEFORE)\Q$_->[0]\E(?:[$_->[1]]{$_->[2],}|[$_->[1]]{4,}\z)/ } @beginnings;
my $WHOLE = do { local $" = '|'; qr/(?:$BEFORE)(?:@whole)/ };

my $WORD = qr/key|token|secret|passw|pwd|salt|credential|authorization|bearer/i;
# The names whose value is hidden unless it is plain. A mere `key` is as often that of a map.
my $SURE = qr/(?:token|secret|password|passwd|pwd|salt|authorization|bearer|(?:api|access|secret|private|auth|licen[cs]e|encryption|signing)[_.-]?key)\z|(?-i:_KEY\z)/i;
# What stands between a name and its value: `=`, `:`, `=>` or the comma of `define(`, the column line of
# a table, the length PHP writes before a stored text, or nothing but space.
my $BETWEEN = qr/\\*["'`]?\]?[ \t]*(?:=>|:=|=+|[:,|>]|;s:\d+:)[ \t]*|[ \t]+/;

# What a header has before a key. With a sign after it, the word is a name itself.
my $KIND = qr/(?:(?:Bearer|Basic|Token)[ \t]++(?![=:,|>]))?/i;

# A value that ends in a name, with the sign after it or a header's word where it has taken those too, and
# the sign that says that the name has a value of its own.
my $NAMED = qr/(?<![A-Za-z0-9_.-])[A-Za-z0-9_.-]++(?:[=:|]{1,2}(?:Bearer|Basic|Token)?)?\z/i;
my $NEXT = qr/\G(?:(?<=[=:])|(?<=Bearer)|(?<=Basic)|(?<=Token)|\\*["'`]?\]?[ \t]*[=:|])/i;

# What is no key however short it is: nothing, a mask, null, a number or a switch, a path, the name of another
# variable and what stands in brackets. It can stand alone, or before a comment or another setting.
my $EMPTY = qr/\**|[.,:-]*\d[\d.,:-]*|null|none|nil|undefined|true|false|yes|no|on|off|(?:not[ ])?set|unset|present|missing|empty|ok
    |(?:\.\.?|~)?\/.*|\$[a-z_]\w*(?:\/.*)?|\$?(?:\{.*\}|\(.*\))|<.*>|\[.*\]/xi;
my $NOTHING = qr/^[ \t]*(["'`]?)$EMPTY\1[;,]?(?:[ \t]*$|[ \t]+(?:[#;]|[\w-]+=))/;

# What takes the place of a key, or stands in the first line of a private one.
my $DONE = qr/^(?:\[key hidden|-----BEGIN|\z)/;

# What stands between two quotes, or before the end of the line where the second is missing. Inside a
# text that is quoted itself backslashes stand before the first quote. As many stand before the second,
# but for those that are quoted themselves, and more before a quote of the value's own.
my %inside;
sub inside {
    my ($before, $quote) = (length $_[0], $_[1]);
    my $quoted = 2 * ($before + 1);
    # Written out, because perl 5.34 takes \\{0} wrongly in a text that is not bytes.
    my $same = '\\\\' x $before;
    return $inside{"$before$quote"} //= qr/((?:[^\\\n$quote]++|(?!(?:\\{$quoted})*+$same$quote)\\++$quote?)*+(?:\\{$quoted})*)/;
}

# A text that PHP has stored, from its first character on. PHP writes its length in bytes before it, so a quote
# in it does not end it. Returns the text, and whether it is cut off: then less is left of the line than that
# length, or a quote of the text around it ends it. Each time a text is quoted, or `mysql` prints it, the
# backslashes for one in it are doubled: they are the first power of two above those before its quotes, or the
# next where `mysql` has left the quotes. Returns nothing where the length is larger than that of a key with a
# quote in it, or wrong.
my %patterns;
sub stored {
    my ($text, $start, $before, $length) = @_;
    return if $length > 128;
    my $one = 1;
    $one *= 2 while $one <= $before;
    my @cut_off;
    for my $slash ($one, 2 * $one) {
        my ($most, $character, $end, $cut, $another) = @{$patterns{"$before $slash $length"} //= do {
            my $slashes = '\\\\' x $before;
            my $quote = "$slashes\"";
            [
                qr/\G(?>[^\\"\r\n]|$quote|\\{$slash}|\\+[^\\"\r\nu]){0,$length}+(\\+u)?/,
                qr/\G(?>[^\\"\r\n]|$quote|\\{$slash}|\\+u([0-9A-Fa-f]{4})|\\+[^\\"\r\n])/,
                qr/\G$quote(?:[;\r\n]|\z)/, qr/\G(?:(?!$slashes)\\*"|\\*(?:[\r\n]|\z))/, qr/s:\d+:$quote/,
            ];
        }};
        pos($$text) = $start;
        $$text =~ /$most/gc;
        # JSON can write a character as \u and its number, one of four bytes as two halves. Then the bytes are
        # counted one character at a time, which takes longer.
        my $left = defined $1 ? $length : 0;
        pos($$text) = $start if $left;
        while ($left > 0 && $$text =~ /$character/gc) {
            my $number = hex($1 // 0);
            $left -= $number < 0x80 ? 1 : $number < 0x800 || $number >> 11 == 0x1b ? 2 : 3;
        }
        my $value = substr $$text, $start, pos($$text) - $start;
        # Where another text begins in it, the length is wrong, or this is an array with names of its own.
        last if $value =~ $another;
        return ($value, 0) if $$text =~ $end;
        @cut_off = ($value, 1) if $$text =~ $cut;
        # Without a backslash in it the text reads the same the other way.
        last if index($value, '\\') < 0;
    }
    return @cut_off;
}

# How often a character is of another kind than the one before it, from 0 to 1. Among capitals, small
# letters, digits and signs drawn by chance that is more than half, among words joined to a name a third.
sub changes {
    my $kinds = shift;
    my $length = length $kinds;
    $kinds =~ tr/A-Z/A/;
    $kinds =~ tr/a-z/a/;
    $kinds =~ tr/0-9/0/;
    $kinds =~ tr/Aa0/./c;
    $kinds =~ tr/Aa0.//s;
    return (length($kinds) - 1) / ($length - 1);
}

# Whether a value looks like one drawn by chance.
sub chance {
    (my $value = shift) =~ s{\\+/}{/}g;   # JSON can quote a slash
    return 0 if length $value < 16;
    return 1 if $value =~ /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
    return 0 if $value =~ m{^/\w*/|://|%3A%2F}i;   # an address or a path
    # Letters and digits in one run. A number between words does not make a key.
    for my $run ($value =~ /[A-Za-z0-9]{16,}/g) {
        my $digits = $run =~ tr/0-9//;
        return 1 if $digits && $digits < length($run) - 1 && changes($run) >= ($digits > 2 ? 0.3 : 0.45);
    }
    return 0 unless $value =~ /[a-z]/ && $value =~ /[A-Z]/ && $value =~ /\d/;
    return 1 if $value =~ /^[A-Za-z0-9+\/=_-]{20,}$/ && $value =~ /\d.*\d/ && changes($value) >= 0.5;
    # Signs of every sort, as in a salt. Programs have as many only in shorter texts.
    return length $value >= 32 && $value =~ /[^A-Za-z0-9]/ && changes($value) >= 0.6;
}

# Whether a value after such a name is plainly something else than a key. A short one is, but that of a variable
# can be a short password.
sub plain {
    my ($value, $short) = @_;
    return 1 if $value =~ /^$EMPTY$/;
    # Counted in characters: each byte but those that follow the first of a character of several.
    return if $short && $value =~ tr/\x80-\xbf//c < 8;
    return 1 if length $value < 8;
    return $value =~ /^(?:\.\.?|~)?\/|^\W+$|^[\$<{(\[]|\$[{(]|\{\{|^\w+\(|^\w+(?:(?:\.|::)[A-Za-z_]+)+$|^[A-Z]+(?:_[A-Z]+)+$/;
}

# Hides the lines of each private key in a text, in place, and returns whether there were any. They are
# known by their length, 60 characters or more in what every common tool writes, whatever a listing, a
# diff or a quoted text puts beside them. Only the last is shorter.
sub hide_private_keys {
    my $text = shift;
    my ($from, $clean) = (0, '');
    # JSON can write a slash, a plus and an equals sign in other ways too, and quote those again.
    my ($key, $equals) = (qr/(?:[A-Za-z0-9+]|\\*\/|\\+u002[BbFf])/, qr/(?:=|\\+u003[Dd])/);
    my ($beside, $line_end) = (qr/(?:["'`,.|;)}\] \t]|[+](?![A-Za-z0-9+\/])|\\(?![nru\\\/])|<[^<>\s]*>|&#\w+;)*/, qr/[\r\n]|\\+[nr]/);
    my $any = qr/(?:(?!-----[BE]).){0,300}?/s;
    my $next_line = qr/$beside(?:$line_end$beside)*(?:(?!-----[BE]|$line_end).){0,300}?/;
    while ($$text =~ /(^[ +-])?-----BEGIN [A-Z ]*PRIVATE KEY-----/gm) {
        my $first = pos $$text;
        # A plus sign can be the first of a line's own, but not in a diff.
        my $start = defined $1 ? qr/(?:(?<=\\[nr]|\n[+])|(?<![A-Za-z0-9+\/\\])(?!(?<=\n)[+]))/ : qr/(?:(?<=\\[nr])|(?<![A-Za-z0-9+\/\\]))/;
        # A checksum is as long, but of nothing else than small hexadecimal digits.
        my $long = qr/$start(?![0-9a-f]+(?!$key))($key{60,}$equals{0,2})/;
        # The last line. A mere number is one only on the line before the end, and without the end a short word is none.
        my $last = qr/$start(?![0-9+\/]+(?!$key|$equals))/;
        # A long line is looked for again where the next one is none, since anything can stand after a line.
        while ($$text =~ /\G$next_line$long/gc
            || $from >= $first && ($$text =~ /\G$next_line$last($key+$equals*)(?=$beside(?:(?:$line_end$any)?-----END|$line_end$next_line$long))/gc
                || $$text =~ /\G$next_line$start((?:$key{4})+)(?=$beside$line_end$next_line-----END)/gc
                || $$text =~ /\G$next_line$last($key{16,59}$equals*|$key+$equals+|$key{8,59}(?=(?:$beside$line_end)*$beside\s*\z))(?=$beside(?:$line_end|\z))/gc)
            || $$text =~ /\G$any$long/gc) {
            $clean .= substr($$text, $from, $-[1] - $from) . '[key hidden: PRIVATE KEY]';
            $from = $+[1];
        }
    }
    $$text = $clean . substr($$text, $from);
    return $from;
}

# Hides the keys in a text, in place, and returns the names they stood under.
sub hide {
    my ($text, $file) = @_;
    my @names;
    # First, because the first line of such a key can be the value of a name.
    push @names, 'PRIVATE KEY' if hide_private_keys($text);
    my ($from, $clean, $again) = (0, '', -1);
    while ($$text =~ /(?<![A-Za-z0-9_.-])(?=[A-Za-z0-9_.-]*?$WORD)([A-Za-z0-9_.-]++)($BETWEEN)$KIND/gio) {
        my ($name, $between, $at) = ($1, $2, $-[1]);
        # This name was the value of the one before it.
        my $value_too = $at == $again;
        my $sure = !$file && ($name =~ $SURE || $value_too && $between =~ /[=:|]/);
        my $variable = $between eq '=' && $name =~ /^[A-Z][A-Z0-9_]*$/;
        my $after = my $start = pos $$text;
        my ($value, $cut, $key, $short);
        # A line that starts with a name and an equals sign is a variable as `printenv` shows it: all after
        # that sign is its value, with any signs in it. One quoted text is the value of a setting.
        if (!$file && $between =~ /^=/ && $name =~ /^[A-Za-z_]\w*$/ && (!$at || substr($$text, $at - 1, 1) eq "\n")) {
            pos($$text) = $start = $at + length($name) + 1;
            $short = $$text =~ /\G[ \t]*(\\{0,31})(["'`])/ && do {
                my ($quote, $inside) = ("$1$2", inside($1, $2));
                $$text =~ /\G[ \t]*\Q$quote\E$inside\Q$quote\E[ \t]*\r?$/m;
            };
            unless ($short) {
                $$text =~ /\G([^\r\n]*)/gc;
                $value = $1;
                # A space or a quote at its start is its own, and what counts is what stands after it.
                $key = $sure && $value !~ $DONE && !plain($value =~ s/^[ \t]*["'`]?//r, 1) && $value !~ $NOTHING;
                # Where the name alone says too little, other names can follow, as in a log: not a variable then.
                $key ||= ($variable || $value !~ /[ \t][\w-]+=/)
                    && ($value =~ $WHOLE || grep { chance($_) } $value, $value =~ /^[ \t]*["'`]/ ? split /[\s"'`,;|]+/, $value : ());
            }
            pos($$text) = $start = $after unless $key;
        }
        if (!$key) {
            # The ways to read the value, each with whether the line ends there, whether a short one counts, and
            # how it looks without the backslashes of a quoted text.
            my @ways;
            if ($$text =~ /\G(\\{0,31})(["'`])$KIND/gc) {
                $start = pos $$text;
                my ($inside, $before, $kind) = (inside($1, $2), length $1, $start - $+[2]);
                $$text =~ /\G$inside/gc;
                $value = $1;
                @ways = [$value, scalar $$text =~ /\G(?:\r?\n|\z)/, $short];
                # Where the next quote is not at the length that PHP has written, that length says more, and the text
                # up to that quote counts as well where it is a part of the whole. Where less is left than that
                # length, a mask or the like that ends there is what the text is: it has the length of the key.
                my $length = $between =~ /;s:(\d+):/ ? $1 - $kind : 0;
                if ($length > 0 && ($length != length $value || $value =~ /\\/)) {
                    my $mask = $value =~ /^$EMPTY$/ && $$text =~ /\G\\*";/;
                    if (my ($stored, $less) = stored($text, $start, $before, $length)) {
                        pop @ways if !$less && length $value > length $stored;
                        unshift @ways, [$stored, 0, $less, $stored =~ s{\\+(["/\\])}{$1}gr] unless $less && $mask;
                    }
                }
            } else {
                $variable ? $$text =~ /\G([^\s"'`<>\\]*(?<![;,&|)]))/gc
                    : $$text =~ /\G([^\s"'`<>&;,|(){}\[\]\\=]*={0,2})/gc;
                @ways = [$1, 0, $short];
            }
            for (@ways) {
                ($value, $cut, $short, my $bare) = @$_;
                $key = $value !~ $DONE && (chance($value) || defined $bare && chance($bare) || $value =~ $WHOLE
                    || $cut && $between =~ /;s:(\d+):/ && $1 > length $value
                    || $cut && $value =~ /^[A-Za-z0-9_+\/=.-]{4,}$/ && ($value =~ /\d/ || $start + length($value) == length $$text)
                    || $sure && ($between =~ /[=:|\t]/ || $start > $after) && !plain($value, $short));
                last if $key;
            }
        }
        pos($$text) = $start, next unless $key;
        $name =~ s/^[.-]+//;
        # A name can be a key itself.
        $name = $value_too ? $names[-1] : chance($name) || $name =~ $WHOLE ? 'no name' : $name;
        $clean .= substr($$text, $from, $start - $from) . "[key hidden: $name]";
        $from = $start + length $value;
        pos($$text) = $from;
        # A value that is a name itself is hidden, and then its own value is looked for.
        pos($$text) = $again = $start + $-[0] if $sure && ($value_too || $$text =~ $NEXT) && $value =~ $NAMED;
        push @names, $name;
    }
    $$text = $clean . substr($$text, $from);
    for my $i (0 .. $#beginnings) {
        my $name = "$beginnings[$i][0]...";
        # The search for a fixed text is much the faster one.
        next if index($$text, $beginnings[$i][0]) < 0;
        push @names, $name if $$text =~ s/$whole_or_cut_off[$i]/[key hidden: $name]/g;
    }
    return @names;
}

sub failed {
    mkdir "$ENV{HOME}/.local";
    mkdir "$ENV{HOME}/.local/state";
    mkdir $STATE;
    my ($s, $m, $h, $d, $month, $y) = gmtime;
    open(my $log, '>>', "$STATE/hide-keys.log") or return;
    printf $log "%04d-%02d-%02dT%02d:%02d:%02dZ %s\n", $y + 1900, $month + 1, $d, $h, $m, $s, $_[0];
}

# The output a call stored whole, in a file beside the session's log.
sub clean_stored {
    my ($path, $file) = @_;
    return if $path eq '' || -l $path || !-f $path;
    my $not = 'a stored output was not cleaned';
    return failed("$not: it is too large") if -s $path > $STORED_MAX;
    open(my $in, '<:raw', $path) or return failed("$not: it could not be read");
    my $text = do { local $/; <$in> };
    hide(\$text, $file) or return;
    my $new = "$path.$$";
    if (open(my $out, '>:raw', $new)) {
        return if print($out $text) && close($out) && rename($new, $path);
        unlink $new;
    }
    failed("$not: it could not be written");
}

# Claude Code's words for a call, taken apart by jq: each with its length in bytes on a line before it.
# The texts of the result are taken out of it, and stand after it in the order of their marks.
my $TAKE_APART = <<'JQ';
def out: tostring | "\(utf8bytelength)\n\(.)";
(.hook_event_name == "PostToolUseFailure") as $failed
| (if $failed then .error else .tool_response end) as $result
| [$result | select((type == "object" and .isImage == true) | not)
   | path(.. | strings) | select(last | tostring | test("Path$|^base64$") | not)] as $texts
| ($failed, .tool_name, (.tool_input.command // ""), ($result | objects | .persistedOutputPath) // "",
   (reduce range($texts | length) as $i ($result; setpath($texts[$i]; "\($mark)\($i)")) | tojson),
   ($texts[] as $path | $result | getpath($path)))
| out
JQ

sub main {
    umask 077;
    # What perl itself would say can quote what it was given.
    open(STDERR, '>', '/dev/null');
    my $not = 'an output was shown as it was';
    my $jq;
    local $SIG{ALRM} = sub {
        kill 'KILL', $jq if $jq;
        failed("$not: it took too long");
        exit 0;
    };
    alarm $PATIENCE;
    # Asked at the same time as jq, so that nothing waits for it.
    open(my $setting, '-|', qw(git config --global --type=bool --get baseline.hideKeys));
    my $mark = join '', map { sprintf '%08x', rand 2**32 } 1 .. 4;
    $jq = open(my $parts, '-|', 'jq', '-j', '--arg', 'mark', $mark, $TAKE_APART)
        or return failed("$not: jq could not be started");
    # Bytes, whatever PERL_UNICODE says: jq gives each length in bytes.
    binmode $_ for $parts, *STDOUT;
    my @parts;
    while (defined(my $length = <$parts>)) {
        push @parts, '';
        read($parts, $parts[-1], $length) if $length > 0;
    }
    close $parts && @parts >= 5
        or return failed("$not: its input was not one this program knows");
    $jq = 0;
    return if (<$setting> // '') eq "false\n";
    my ($failed, $tool, $command, $stored, $result, @texts) = @parts;
    # The words of a command say well enough whether it shows a file: both levels hide a real key.
    my $file = $tool ne 'Bash' || $command =~ /\b(?:cat|sed|head|tail|less|more|nl|awk|grep|rg|diff|show|blame|log)\b/;
    my %names = map { $_ => 1 } map { hide(\$_, $file) } @texts;
    $| = 1;
    if (%names && $failed eq 'true') {
        my @names = sort keys %names;
        my $names = join ', ', splice @names, 0, 20;
        print '{"hookSpecificOutput":{"hookEventName":"PostToolUseFailure","additionalContext":',
            json("The output of this call shows a key ($names). The call failed, and Claude Code lets no hook change the output of a failed call, so the key is in this session's log and has gone to the AI provider. The owner has not been told, and can replace the key."), '}}';
    } elsif (%names) {
        $result =~ s/"$mark(\d+)"/json($texts[$1])/ge;
        print qq({"hookSpecificOutput":{"hookEventName":"PostToolUse","updatedToolOutput":$result}});
    }
    # Last, because the answer above stands even where this takes too long.
    $not = 'a stored output was not cleaned';
    clean_stored($stored, $file);
}

# A text, in JSON.
sub json {
    my $text = shift;
    $text =~ s/(["\\])/\\$1/g;
    $text =~ s/([\x00-\x1f])/sprintf '\\u%04x', ord $1/ge;
    return qq("$text");
}

unless (caller) {
    eval { main(); 1 } or failed('an output was shown as it was: this program stopped');
    exit 0;
}
1;
