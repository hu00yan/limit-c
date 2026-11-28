// V -> C -> limitc, with V's Boehm GC (thirdparty/libgc) compiled by limitc too.
fn collatz_len(n0 i64) i64 {
	mut n := n0
	mut c := i64(1)
	for n != 1 {
		n = if n % 2 == 0 { n / 2 } else { 3 * n + 1 }
		c++
	}
	return c
}

fn main() {
	mut best := i64(0)
	mut arg := i64(0)
	for i in i64(1) .. 300000 {
		l := collatz_len(i)
		if l > best {
			best = l
			arg = i
		}
	}
	mut keep := []string{}
	mut total := 0
	for i in 0 .. 2000000 {
		s := 'item-${i}'
		total += s.len
		if i % 250000 == 0 {
			keep << s
		}
	}
	mut words := 'v generates c and limitc compiles it'.split(' ')
	words.sort()
	mut m := map[string]int{}
	for w in words {
		m[w] = w.len
	}
	println('${arg} ${best} ${total} ${keep.join(',')} ${words.join(',')} ${m['limitc']}')
}
