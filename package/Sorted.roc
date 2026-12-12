## Sorting small lists of numbers deterministically, without the builtin
## sort.
##
## Internal. `List.sort_with` takes the first item as its pivot, so sorted
## and equal-key input, which fonts and shaped runs mostly give, costs
## quadratic time. This module checks order first (one pass), so increasing
## and decreasing input costs one pass and one list, and otherwise sorts by
## bottom-up merging: at most about 2 n log2 n comparisons and two lists of
## n numbers, whatever the input.
Sorted :: {}.{

	## The distinct values of a list, in increasing order.
	unique : List(U64) -> List(U64)
	unique = |values| {
		n = values.len()
		var $increasing = True
		var $decreasing = True
		var $k = 1
		while $k < n and ($increasing or $decreasing) {
			a = values.get($k - 1) ?? 0
			b = values.get($k) ?? 0
			if b < a {
				$increasing = False
			}
			if b > a {
				$decreasing = False
			}
			$k = $k + 1
		}
		if $increasing {
			Sorted.dedupe(values, False)
		} else if $decreasing {
			Sorted.dedupe(values, True)
		} else {
			Sorted.dedupe(Sorted.merge_sort(values), False)
		}
	}

	## Drop repeats from a list in order (increasing, or decreasing read
	## backwards when `backwards`), giving them in increasing order.
	dedupe : List(U64), Bool -> List(U64)
	dedupe = |values, backwards| {
		n = values.len()
		var $out = List.with_capacity(n)
		for i in 0..<n {
			v = values.get(if (backwards) n - 1 - i else i) ?? 0
			match $out.last() {
				Ok(last) if last == v => {}
				_ => {
					$out = $out.append(v)
				}
			}
		}
		$out
	}

	## The values in increasing order: in place by insertion for short
	## lists (at most 64 values, at most 2016 shifts), by `merge_sort` for
	## longer ones.
	sort : List(U64) -> List(U64)
	sort = |values| {
		n = values.len()
		if n > 64 {
			return Sorted.merge_sort(values)
		}
		var $out = values
		for i in 1..<n {
			v = $out.get(i) ?? 0
			var $j = i
			while $j > 0 and ($out.get($j - 1) ?? 0) > v {
				# `$j <= i < n`.
				$out = $out.set($j, $out.get($j - 1) ?? 0) ?? []
				$j = $j - 1
			}
			# `$j <= i < n`.
			$out = $out.set($j, v) ?? []
		}
		$out
	}

	## The values in increasing order: runs of width 1, 2, 4, ... merged
	## from one list into the other until one run holds everything. Ties
	## keep their order (it does not matter for numbers).
	merge_sort : List(U64) -> List(U64)
	merge_sort = |values| {
		n = values.len()
		var $from = values
		var $width = 1
		while $width < n {
			var $to = List.with_capacity(n)
			var $start = 0
			while $start < n {
				middle = ($start + $width).min(n)
				end = ($start + 2 * $width).min(n)
				var $i = $start
				var $j = middle
				while $i < middle or $j < end {
					a = $from.get($i) ?? 0
					b = $from.get($j) ?? 0
					if $j >= end or ($i < middle and a <= b) {
						$to = $to.append(a)
						$i = $i + 1
					} else {
						$to = $to.append(b)
						$j = $j + 1
					}
				}
				$start = end
			}
			$from = $to
			$width = 2 * $width
		}
		$from
	}
}

## Empty and singleton inputs keep their contents.
expect [Sorted.unique([]), Sorted.unique([7])] == [[], [7]]

## Both monotone paths discard adjacent duplicates.
expect {
	Sorted.unique([1, 1, 2, 5, 5, 5]) == [1, 2, 5] and
		Sorted.unique([9, 9, 4, 0, 0]) == [0, 4, 9] and
			Sorted.unique([5, 5, 5]) == [5]
}

## Equal values in separate merge runs collapse to one.
expect Sorted.unique([3, 1, 2, 3, 0, 9, 1, 8, 2]) == [0, 1, 2, 3, 8, 9]

## An odd final run can hold the middle value.
expect Sorted.unique([2, 1, 3]) == [1, 2, 3]

## Sorting preserves multiplicity.
expect [Sorted.sort([]), Sorted.sort([3, 1, 2, 3, 0])] == [[], [0, 1, 2, 3, 3]]

## Multiplication by 17 permutes each of these sizes. Check both sides of
## the insertion sort cutoff and a longer merge with an incomplete run.
expect {
	[64.U64, 65, 200].all(
		|size| {
			ordered = List.repeat(0.U64, size).map_with_index(|_, i| i)
			shuffled = ordered.map(|i| (i * 17) % size)
			Sorted.sort(shuffled) == ordered and Sorted.merge_sort(shuffled) == ordered
		},
	)
}
