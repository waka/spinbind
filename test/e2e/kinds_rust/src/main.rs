// すべての型の組み合わせを Rust から通す e2e テスト
use kinds_core::kinds as k;
use std::collections::HashMap;

fn sorted<K: Ord, V: Ord>(m: HashMap<K, V>) -> Vec<(K, V)> {
    let mut v: Vec<_> = m.into_iter().collect();
    v.sort();
    v
}

fn main() {
    println!("flip: {}", k::flip(true).unwrap());
    println!("echo_opt: {:?} {:?} {:?}", k::echo_opt(Some("x")).unwrap(), k::echo_opt(Some("")).unwrap(), k::echo_opt(None).unwrap());
    println!("count_opt: {} {} {}", k::count_opt(Some(&[1, 2])).unwrap(), k::count_opt(Some(&[])).unwrap(), k::count_opt(None).unwrap());
    println!("upcase_all: {:?}", k::upcase_all(&["ab", "", "ß"]).unwrap());
    println!("doubles: {:?}", k::doubles(&[1.5, -2.0]).unwrap());

    let mut h = HashMap::new();
    h.insert("a".to_string(), 2);
    h.insert("b".to_string(), 5);
    println!("hsum(&HashMap): {}", k::hsum(&h).unwrap());
    println!("hsum(vec): {}", k::hsum(vec![("x", 1), ("y", 10)]).unwrap());
    println!("swap: {:?}", sorted(k::swap([("k1", "v1"), ("k2", "v2")]).unwrap()));
    println!("squares: {:?}", sorted(k::squares([(1, 3), (2, -4)]).unwrap()));
    println!("tag: {:?}", sorted(k::tag(vec![(1, "a".to_string()), (2, "b".to_string())]).unwrap()));
    println!("hsum_opt: {} {}", k::hsum_opt(Some([("a", 1), ("b", 2)])).unwrap(), k::hsum_opt(None::<Vec<(&str, i64)>>).unwrap());
    println!("or_zero: {} {}", k::or_zero(Some(2.5)).unwrap(), k::or_zero(None).unwrap());

    println!("bumped(before): {:?}", k::bumped().unwrap());
    k::bump().unwrap();
    k::bump().unwrap();
    println!("bumped(after): {:?}", k::bumped().unwrap());

    println!("split_opt: {:?} {:?}", k::split_opt("a,b").unwrap(), k::split_opt("").unwrap());
    println!("counts_opt: {:?} {:?}", k::counts_opt(3).unwrap(), k::counts_opt(-1).unwrap());
    match k::binary() {
        Ok(s) => println!("binary: unexpected ok {:?}", s),
        Err(e) => println!("binary: {}", e.class),
    }
    println!("nil_elem: {:?}", k::nil_elem().unwrap());
}
