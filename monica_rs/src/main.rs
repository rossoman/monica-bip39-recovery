use std::collections::{HashSet, HashMap};
use std::fs::{self, File};
use std::io::{BufWriter, Write};
use std::sync::{Arc, OnceLock, atomic::{AtomicU64, AtomicBool, Ordering}};
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use std::thread;

use bitcoin::bip32::{Xpriv, DerivationPath};
use bitcoin::secp256k1::{Secp256k1, PublicKey as Secp256k1PublicKey, All};
use bitcoin::{Network, CompressedPublicKey, Address, PublicKey as BitcoinPublicKey};
use bitcoin::hashes::{hash160, Hash};
use bitcoin::base58;
use pbkdf2::pbkdf2_hmac;
use sha2::{Sha256, Sha512, Digest};
use tiny_keccak::{Keccak, Hasher};
use crossbeam_channel::{bounded, Sender, Receiver};

static WORDS: &str = include_str!("wordlist.txt");

static WORDLIST: OnceLock<Vec<&'static str>> = OnceLock::new();
static WORD_MAP: OnceLock<HashMap<&'static str, usize>> = OnceLock::new();

fn get_wordlist() -> &'static [&'static str] {
    WORDLIST.get_or_init(|| WORDS.lines().collect())
}

fn get_word_map() -> &'static HashMap<&'static str, usize> {
    WORD_MAP.get_or_init(|| {
        get_wordlist().iter().enumerate().map(|(i, &w)| (w, i)).collect()
    })
}

fn word_index(word: &str) -> Option<usize> {
    get_word_map().get(word).copied()
}

// Exactly 128 valid 12th words for the 11 known words (BIP39 checksum)
fn last_word_candidates(words: &[&str]) -> Vec<&'static str> {
    let wordlist = get_wordlist();
    let mut entropy = [0u8; 16];
    let mut bitpos = 0usize;

    for w in words {
        let idx = word_index(w).unwrap();
        for b in (0..11).rev() {
            if (idx >> b) & 1 == 1 {
                entropy[bitpos / 8] |= 1 << (7 - (bitpos % 8));
            }
            bitpos += 1;
        }
    }

    let mut candidates = Vec::with_capacity(128);
    for tail in 0..128usize {
        let mut e = entropy;
        let mut bp = bitpos;
        for b in (0..7).rev() {
            if (tail >> b) & 1 == 1 {
                e[bp / 8] |= 1 << (7 - (bp % 8));
            }
            bp += 1;
        }
        let hash = Sha256::digest(&e);
        let checksum = (hash[0] >> 4) as usize;
        let idx = (tail << 4) | checksum;
        candidates.push(wordlist[idx]);
    }
    candidates
}

fn mnemonic_to_seed(phrase: &str) -> [u8; 64] {
    let mut seed = [0u8; 64];
    pbkdf2_hmac::<Sha512>(phrase.as_bytes(), b"mnemonic", 2048, &mut seed);
    seed
}

struct WalletResult {
    phrase: String,
    legacy: String,
    nested: String,
    native: String,
    eth: String,
}

fn keccak256(data: &[u8]) -> [u8; 32] {
    let mut keccak = Keccak::v256();
    let mut out = [0u8; 32];
    keccak.update(data);
    keccak.finalize(&mut out);
    out
}

// EIP-55 checksummed hex address (matches go-ethereum crypto.PubkeyToAddress().Hex())
fn to_eip55(addr: &[u8]) -> String {
    let lower = hex::encode(addr);
    let hash = keccak256(lower.as_bytes());
    let hash_hex = hex::encode(hash);
    let mut s = String::with_capacity(42);
    s.push_str("0x");
    for (i, c) in lower.chars().enumerate() {
        if c.is_ascii_digit() {
            s.push(c);
        } else {
            let nibble = u8::from_str_radix(&hash_hex[i..i + 1], 16).unwrap();
            if nibble >= 8 { s.push(c.to_ascii_uppercase()); } else { s.push(c); }
        }
    }
    s
}

fn derive_addresses(secp: &Secp256k1<All>, phrase: &str, want_eth: bool) -> Option<WalletResult> {
    let seed = mnemonic_to_seed(phrase);
    let master = Xpriv::new_master(Network::Bitcoin, &seed).ok()?;

    let derive_compressed = |path: &str| -> Option<[u8; 33]> {
        let dp: DerivationPath = path.parse().ok()?;
        let child = master.derive_priv(secp, &dp).ok()?;
        let pubkey = Secp256k1PublicKey::from_secret_key(secp, &child.private_key);
        Some(pubkey.serialize())
    };

    let to_ck = |pk: &[u8; 33]| -> Option<CompressedPublicKey> {
        let secp_pk = Secp256k1PublicKey::from_slice(pk).ok()?;
        CompressedPublicKey::try_from(BitcoinPublicKey::new(secp_pk)).ok()
    };

    // Legacy m/44'/0'/0'/0/0 — standard P2PKH
    let pk44 = derive_compressed("m/44'/0'/0'/0/0")?;
    let legacy = Address::p2pkh(to_ck(&pk44)?, Network::Bitcoin).to_string();

    // Nested SegWit m/49'/0'/0'/0/0 — correct BIP49: P2SH(OP_0 || PUSH20 || Hash160(pubkey))
    let pk49 = derive_compressed("m/49'/0'/0'/0/0")?;
    let kh = hash160::Hash::hash(&pk49);
    let mut redeem = Vec::with_capacity(22);
    redeem.push(0x00u8); // OP_0
    redeem.push(0x14u8); // PUSH 20 bytes
    redeem.extend_from_slice(kh.as_byte_array());
    let script_hash = hash160::Hash::hash(&redeem);
    let mut payload = Vec::with_capacity(21);
    payload.push(0x05u8); // mainnet P2SH version
    payload.extend_from_slice(script_hash.as_byte_array());
    let nested = base58::encode_check(&payload);

    // Native SegWit m/84'/0'/0'/0/0 — standard P2WPKH
    let pk84 = derive_compressed("m/84'/0'/0'/0/0")?;
    let native = Address::p2wpkh(&to_ck(&pk84)?, Network::Bitcoin).to_string();

    // ETH m/44'/60'/0'/0/0 — EIP-55 checksummed (skipped with -no-eth)
    let eth = if want_eth {
        let dp: DerivationPath = "m/44'/60'/0'/0/0".parse().ok()?;
        let child = master.derive_priv(secp, &dp).ok()?;
        let eth_pubkey = Secp256k1PublicKey::from_secret_key(secp, &child.private_key);
        let uncompressed = eth_pubkey.serialize_uncompressed();
        let eth_hash = keccak256(&uncompressed[1..]);
        to_eip55(&eth_hash[12..])
    } else {
        String::new()
    };

    Some(WalletResult { phrase: phrase.to_string(), legacy, nested, native, eth })
}

// Heap's algorithm, streaming with early stop (yield returns false => stop). Matches Go.
fn permute<F: FnMut(&[String]) -> bool>(a: &mut Vec<String>, yield_fn: &mut F) {
    fn generate<F: FnMut(&[String]) -> bool>(a: &mut Vec<String>, k: usize, yield_fn: &mut F) -> bool {
        if k == 1 {
            return yield_fn(a);
        }
        for i in 0..k {
            if !generate(a, k - 1, yield_fn) {
                return false;
            }
            if k % 2 == 0 {
                a.swap(i, k - 1);
            } else {
                a.swap(0, k - 1);
            }
        }
        true
    }
    let n = a.len();
    generate(a, n, yield_fn);
}

// POST батча адресов в API. Тело: {"addresses":["...","..."]}.
// Адреса — только base58/bech32/hex, экранирование не нужно. Ретрай 3x, затем fallback в файл.
fn post_batch(url: &str, token: &Option<String>, addrs: &[String]) -> bool {
    if addrs.is_empty() { return true; }
    let mut body = String::with_capacity(addrs.len() * 48 + 16);
    body.push_str("{\"addresses\":[");
    for (i, a) in addrs.iter().enumerate() {
        if i > 0 { body.push(','); }
        body.push('"');
        body.push_str(a);
        body.push('"');
    }
    body.push_str("]}");

    for attempt in 0..3u32 {
        let mut req = ureq::post(url).set("Content-Type", "application/json");
        if let Some(t) = token {
            req = req.set("Authorization", &format!("Bearer {}", t));
        }
        match req.send_string(&body) {
            Ok(_) => return true,
            Err(e) => {
                eprintln!("\n⚠️ API POST не удался (попытка {}/3): {}", attempt + 1, e);
                thread::sleep(std::time::Duration::from_millis(500 * (attempt as u64 + 1)));
            }
        }
    }
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open("failed_batches.txt") {
        for a in addrs { let _ = writeln!(f, "{}", a); }
    }
    eprintln!("\n⚠️ Батч из {} адресов сохранён в failed_batches.txt", addrs.len());
    false
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let mut words_input = String::new();
    let mut out_base = "results".to_string();
    let mut limit: u64 = 0;
    let cores = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4);
    let mut workers: usize = (cores / 2).max(1); // по умолчанию — половина ядер, чтобы не грузить весь сервер
    let mut want_eth = true;
    let mut api: Option<String> = None;
    let mut api_token: Option<String> = None;
    let mut nice_val: i32 = 10; // по умолчанию низкий приоритет: отдаёт CPU другим процессам
    let mut from: u64 = 0;      // шард: нижняя граница индекса перестановки (включительно)
    let mut to: u64 = 0;        // шард: верхняя граница (исключительно); 0 = до конца
    let mut target_eth: Option<String> = None; // восстановление своего кошелька: писать только совпавшие фразы

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "-words"     => { words_input = args.get(i+1).cloned().unwrap_or_default(); i += 2; }
            "-out"       => { out_base = args.get(i+1).cloned().unwrap_or(out_base); i += 2; }
            "-limit"     => { limit = args.get(i+1).and_then(|v| v.parse().ok()).unwrap_or(0); i += 2; }
            "-workers"   => { workers = args.get(i+1).and_then(|v| v.parse().ok()).unwrap_or(workers).max(1); i += 2; }
            "-no-eth"    => { want_eth = false; i += 1; }
            "-api"       => { api = args.get(i+1).cloned(); i += 2; }
            "-api-token" => { api_token = args.get(i+1).cloned(); i += 2; }
            "-nice"      => { nice_val = args.get(i+1).and_then(|v| v.parse().ok()).unwrap_or(nice_val); i += 2; }
            "-from"      => { from = args.get(i+1).and_then(|v| v.parse().ok()).unwrap_or(0); i += 2; }
            "-to"        => { to = args.get(i+1).and_then(|v| v.parse().ok()).unwrap_or(0); i += 2; }
            "-target"    => { target_eth = args.get(i+1).cloned(); i += 2; }
            _ => i += 1,
        }
    }

    // Если задан целевой адрес — ETH нужен обязательно (сверяем по нему)
    if target_eth.is_some() {
        want_eth = true;
    }

    // Низкий приоритет по умолчанию (увеличение niceness прав не требует).
    // nice — Unix-only; на Windows игнорируется.
    #[cfg(unix)]
    unsafe { libc::setpriority(libc::PRIO_PROCESS, 0, nice_val); }
    let range_hi = if to > 0 { to.to_string() } else { "∞".to_string() };
    let nice_note = if cfg!(unix) { nice_val.to_string() } else { format!("{} (игнор. на Windows)", nice_val) };
    eprintln!("ℹ️ воркеров: {} из {} ядер | nice: {} | диапазон: [{}, {})", workers, cores, nice_note, from, range_hi);

    if words_input.is_empty() {
        eprint!("Введите 11 слов: ");
        let _ = std::io::stderr().flush();
        std::io::stdin().read_line(&mut words_input).unwrap();
    }

    let words: Vec<String> = words_input.split_whitespace().map(|s| s.to_lowercase()).collect();
    if words.len() != 11 {
        eprintln!("❌ Нужно ровно 11 слов, получено {}", words.len());
        std::process::exit(1);
    }

    let _ = get_word_map();
    for w in &words {
        if word_index(w).is_none() {
            eprintln!("❌ Слово не из BIP39: {}", w);
            std::process::exit(1);
        }
    }

    let processed = Arc::new(AtomicU64::new(0));
    let valid_cnt = Arc::new(AtomicU64::new(0));
    let start = Instant::now();

    // Куда писать: теперь ВСЕГДА создаём outdir.
    // wallets.txt пишется всегда; addresses.txt — только без API.
    let ts = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs();
    let outdir = format!("{}/{}", out_base, ts);
    fs::create_dir_all(&outdir).unwrap();

    // result pipeline: workers -> result channel -> single writer/sender thread
    let (result_tx, result_rx): (Sender<WalletResult>, Receiver<WalletResult>) = bounded(10000);
    let writer_handle = {
        let api = api.clone();
        let api_token = api_token.clone();
        let outdir = outdir.clone();
        let target_eth = target_eth.clone();
        thread::spawn(move || {
            // Режим восстановления: только совпавшие фразы, ничего больше
            if target_eth.is_some() {
                let mut rf = BufWriter::with_capacity(
                    1 << 16,
                    File::create(format!("{}/found.txt", outdir)).unwrap(),
                );
                for r in result_rx.iter() {
                    let _ = writeln!(rf, "{} ({})", r.phrase, r.eth);
                }
                rf.flush().unwrap();
                return;
            }

            // wallets.txt — всегда
            let mut wf = BufWriter::with_capacity(
                1 << 20,
                File::create(format!("{}/wallets.txt", outdir)).unwrap(),
            );

            // addresses.txt — только если API НЕ задан
            let mut af = if api.is_none() {
                Some(BufWriter::with_capacity(
                    1 << 20,
                    File::create(format!("{}/addresses.txt", outdir)).unwrap(),
                ))
            } else {
                None
            };

            // Буфер для API — копим все адреса куска и шлём одним POST (без дробления)
            let mut buf: Vec<String> = Vec::new();

            for r in result_rx.iter() {
                // wallets.txt — всегда
                if r.eth.is_empty() {
                    let _ = write!(wf, "{};{};{};{}\n", r.phrase, r.legacy, r.nested, r.native);
                } else {
                    let _ = write!(wf, "{};{};{};{};{}\n", r.phrase, r.legacy, r.nested, r.native, r.eth);
                }

                // addresses.txt — только без API
                if let Some(af) = af.as_mut() {
                    if r.eth.is_empty() {
                        let _ = write!(af, "{}\n{}\n{}\n", r.legacy, r.nested, r.native);
                    } else {
                        let _ = write!(af, "{}\n{}\n{}\n{}\n", r.legacy, r.nested, r.native, r.eth);
                    }
                }

                // API — только если задан: копим, не дробим
                if api.is_some() {
                    buf.push(r.legacy);
                    buf.push(r.nested);
                    buf.push(r.native);
                    if !r.eth.is_empty() { buf.push(r.eth); }
                }
            }

            // Весь кусок уходит в API одним POST'ом (без деления на пачки)
            if let Some(ref api_url) = api {
                post_batch(api_url, &api_token, &buf);
            }

            wf.flush().unwrap();
            if let Some(mut af) = af {
                af.flush().unwrap();
            }
        })
    };

    // phrase pipeline: producer -> phrase channel -> N workers
    let (phrase_tx, phrase_rx): (Sender<String>, Receiver<String>) = bounded(10000);
    let target_eth_arc = Arc::new(target_eth);
    let mut worker_handles = Vec::with_capacity(workers);
    for _ in 0..workers {
        let rx = phrase_rx.clone();
        let rtx = result_tx.clone();
        let valid = Arc::clone(&valid_cnt);
        let target = Arc::clone(&target_eth_arc);
        worker_handles.push(thread::spawn(move || {
            let secp = Secp256k1::new(); // one context per worker thread
            for phrase in rx.iter() {
                if let Some(r) = derive_addresses(&secp, &phrase, want_eth) {
                    // -target: пропускаем всё кроме совпадений с целевым адресом
                    if let Some(ref t) = *target {
                        if r.eth.to_lowercase() != t.to_lowercase() {
                            continue;
                        }
                    }
                    valid.fetch_add(1, Ordering::Relaxed);
                    let _ = rtx.send(r);
                }
            }
        }));
    }
    drop(phrase_rx);
    drop(result_tx);

    // stats thread
    let running = Arc::new(AtomicBool::new(true));
    let stats_handle = {
        let proc = Arc::clone(&processed);
        let valid = Arc::clone(&valid_cnt);
        let running = Arc::clone(&running);
        thread::spawn(move || {
            while running.load(Ordering::Relaxed) {
                thread::sleep(std::time::Duration::from_secs(2));
                if !running.load(Ordering::Relaxed) { break; }
                let p = proc.load(Ordering::Relaxed);
                let v = valid.load(Ordering::Relaxed);
                let el = start.elapsed().as_secs_f64().max(0.001);
                eprint!("\r⏳ перестановок: {} | фраз: {} | скорость: {:.0} перест/с   ",
                    p, v, p as f64 / el);
                let _ = std::io::stderr().flush();
            }
        })
    };

    // producer: stream permutations with dedup + limit, exactly like Go
    let mut arr = words.clone();
    let mut seen: HashSet<String> = HashSet::new();
    let mut raw_idx: u64 = 0;   // позиция в последовательности Heap (до дедупа) — ключ шардинга
    let mut produced: u64 = 0;  // реально отдано (после дедупа и диапазона) — для -limit
    {
        let proc = Arc::clone(&processed);
        permute(&mut arr, &mut |perm: &[String]| -> bool {
            let idx = raw_idx;
            raw_idx += 1;
            if idx < from { return true; }            // ниже диапазона шарда — пропуск (без крипто)
            if to > 0 && idx >= to { return false; }  // выше диапазона — стоп
            if limit > 0 && produced >= limit {
                return false;
            }
            let key = perm.join(" ");
            if !seen.insert(key.clone()) {
                return true;
            }
            produced += 1;

            let perm_refs: Vec<&str> = perm.iter().map(|s| s.as_str()).collect();
            let candidates = last_word_candidates(&perm_refs);
            for last in &candidates {
                let phrase = format!("{} {}", key, last);
                if phrase_tx.send(phrase).is_err() {
                    return false;
                }
            }
            proc.fetch_add(1, Ordering::Relaxed);
            true
        });
    }
    drop(phrase_tx);

    for h in worker_handles { let _ = h.join(); }
    let _ = writer_handle.join();
    running.store(false, Ordering::Relaxed);
    let _ = stats_handle.join();

    let elapsed = start.elapsed();
    let p = processed.load(Ordering::Relaxed);
    let v = valid_cnt.load(Ordering::Relaxed);

    eprintln!("\n\n✅ Готово");
    println!("Перестановок: {}", p);
    if target_eth_arc.is_some() {
        println!("Совпадений: {}", v);
        println!("Время: {:.1}с", elapsed.as_secs_f64());
        println!("Средняя скорость: {:.0} перест/с", p as f64 / elapsed.as_secs_f64().max(0.001));
        println!("Результаты: {}/found.txt", outdir);
    } else {
        println!("Валидных фраз: {}", v);
        println!("Время: {:.1}с", elapsed.as_secs_f64());
        println!("Средняя скорость: {:.0} перест/с", p as f64 / elapsed.as_secs_f64().max(0.001));
        println!("Файлы: {}", outdir);
        if let Some(a) = &api {
            println!("Отправлено в API: {}", a);
        }
    }
}