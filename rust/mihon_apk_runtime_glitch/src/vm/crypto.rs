use super::*;
use aes::cipher::{generic_array::GenericArray, BlockDecrypt, BlockEncrypt, KeyInit};

const NO_ALGORITHM: GuestException = GuestException::Raised(
    "Ljava/security/NoSuchAlgorithmException;",
    "algorithm not available",
);
const BAD_KEY: GuestException = GuestException::Raised(
    "Ljava/security/InvalidKeyException;",
    "invalid AES key length",
);
const BAD_IV: GuestException = GuestException::Raised(
    "Ljava/security/InvalidAlgorithmParameterException;",
    "wrong IV length",
);
const BAD_BLOCK: GuestException = GuestException::Raised(
    "Ljavax/crypto/IllegalBlockSizeException;",
    "data is not a multiple of the block length",
);
const BAD_PADDING: GuestException =
    GuestException::Raised("Ljavax/crypto/BadPaddingException;", "bad padding");

enum Aes {
    Short(aes::Aes128),
    Middle(aes::Aes192),
    Long(aes::Aes256),
}
impl Aes {
    fn new(key: &[u8]) -> Result<Self> {
        Ok(match key.len() {
            16 => Self::Short(aes::Aes128::new(key.into())),
            24 => Self::Middle(aes::Aes192::new(key.into())),
            32 => Self::Long(aes::Aes256::new(key.into())),
            _ => bail!(BAD_KEY),
        })
    }
    fn block(&self, block: &mut [u8; 16], encrypt: bool) {
        let block = GenericArray::from_mut_slice(block);
        match (self, encrypt) {
            (Self::Short(k), true) => k.encrypt_block(block),
            (Self::Short(k), false) => k.decrypt_block(block),
            (Self::Middle(k), true) => k.encrypt_block(block),
            (Self::Middle(k), false) => k.decrypt_block(block),
            (Self::Long(k), true) => k.encrypt_block(block),
            (Self::Long(k), false) => k.decrypt_block(block),
        }
    }
    fn run(
        &self,
        mode: &str,
        padded: bool,
        encrypt: bool,
        iv: [u8; 16],
        mut data: Vec<u8>,
    ) -> Result<Vec<u8>> {
        if mode == "CTR" {
            let mut counter = u128::from_be_bytes(iv);
            for part in data.chunks_mut(16) {
                let mut stream = counter.to_be_bytes();
                self.block(&mut stream, true);
                part.iter_mut().zip(stream).for_each(|(b, s)| *b ^= s);
                counter = counter.wrapping_add(1);
            }
            return Ok(data);
        }
        if padded && encrypt {
            let fill = 16 - data.len() % 16;
            data.resize(data.len() + fill, fill as u8);
        }
        let (blocks, rest) = data.as_chunks_mut::<16>();
        ensure!(rest.is_empty(), BAD_BLOCK);
        let mut last = iv;
        for block in blocks {
            let before = *block;
            if mode == "CBC" && encrypt {
                block.iter_mut().zip(last).for_each(|(b, l)| *b ^= l);
            }
            self.block(block, encrypt);
            if mode == "CBC" && !encrypt {
                block.iter_mut().zip(last).for_each(|(b, l)| *b ^= l);
            }
            last = if encrypt { *block } else { before };
        }
        if padded && !encrypt && !data.is_empty() {
            let fill = data[data.len() - 1] as usize;
            ensure!(
                (1..=16).contains(&fill)
                    && data[data.len() - fill..]
                        .iter()
                        .all(|b| *b as usize == fill),
                BAD_PADDING
            );
            data.truncate(data.len() - fill);
        }
        Ok(data)
    }
}

fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
    use sha2::{Digest, Sha256};
    let mut block = [0u8; 64];
    if key.len() > 64 {
        block[..32].copy_from_slice(&Sha256::digest(key))
    } else {
        block[..key.len()].copy_from_slice(key)
    }
    let inner = Sha256::new()
        .chain_update(block.map(|b| b ^ 0x36))
        .chain_update(data)
        .finalize();
    let outer = Sha256::new()
        .chain_update(block.map(|b| b ^ 0x5c))
        .chain_update(inner);
    outer.finalize().into()
}

impl Vm<'_> {
    fn byte_part(&self, array: &V, range: &[V]) -> Result<Vec<u8>> {
        let mut items = &self.get(array)?.items[..];
        if let [N(start), N(len)] = range {
            let from = items.get(usize::try_from(*start)?..);
            items = from
                .and_then(|items| items.get(..usize::try_from(*len).ok()?))
                .context("byte range")?;
        }
        items.iter().map(|b| Ok(b.num()? as u8)).collect()
    }
    pub(super) fn crypto(&mut self, m: &Member, args: &[V], depth: usize) -> Result<V> {
        let class = &*m.class;
        match (class, &*m.name, args) {
            ("Ljavax/crypto/spec/SecretKeySpec;", "<init>", [r, key, S(_)]) => {
                self.edit(r)?.items = self.copy_items(key)?;
            }
            ("Ljavax/crypto/spec/SecretKeySpec;", "getEncoded", [r]) => {
                let key = self.copy_items(r)?;
                return self.collection("[B", key);
            }
            ("Ljavax/crypto/Mac;", "getInstance", [S(name)]) => {
                ensure!(name.eq_ignore_ascii_case("HmacSHA256"), NO_ALGORITHM);
                return self.alloc(class);
            }
            ("Ljavax/crypto/Mac;", "init", [r, key]) => {
                self.edit(r)?.items = self.copy_items(key)?;
            }
            ("Ljavax/crypto/Mac;", "doFinal", [r, data]) => {
                let key = self.byte_part(r, &[])?;
                let sum = hmac_sha256(&key, &self.byte_part(data, &[])?);
                let sum = sum.into_iter().map(|b| N(b as i8 as i64)).collect();
                return self.collection("[B", sum);
            }
            ("Ljavax/crypto/spec/IvParameterSpec;", "<init>", [r, bytes, range @ ..]) => {
                let bytes = self.byte_part(bytes, range)?;
                self.edit(r)?.items = bytes.into_iter().map(|b| N(b as i8 as i64)).collect();
            }
            // shortcut: AES in ECB, CBC and CTR; add GCM when a package needs
            // it for more than attesting a device.
            ("Ljavax/crypto/Cipher;", "getInstance", [S(name), ..]) => {
                let name = name.to_ascii_uppercase();
                let (mode, padding) = match name.split('/').collect::<Vec<_>>()[..] {
                    ["AES"] => ("ECB", "PKCS5PADDING"),
                    ["AES", mode @ ("ECB" | "CBC" | "CTR"), padding] => (mode, padding),
                    _ => bail!(NO_ALGORITHM),
                };
                let padded = match padding {
                    "PKCS5PADDING" | "PKCS7PADDING" => 1,
                    "NOPADDING" => 0,
                    _ => bail!(NO_ALGORITHM),
                };
                let cipher = self.object(class, "mode", S(mode.into()))?;
                self.set(&cipher, "padded", N(padded))?;
                return Ok(cipher);
            }
            ("Ljavax/crypto/Cipher;", "init", [r, N(operation @ (1 | 2)), key, iv @ ..]) => {
                Aes::new(&self.byte_part(key, &[])?)?;
                let iv = match iv {
                    [iv @ R(_)] => iv.clone(),
                    _ => N(0),
                };
                if self.field(r, "mode", "cipher")?.text()? != "ECB" {
                    ensure!(iv != N(0) && self.get(&iv)?.items.len() == 16, BAD_IV);
                }
                self.set(r, "encrypt", N((*operation == 1) as i64))?;
                self.set(r, "key", key.clone())?;
                self.set(r, "iv", iv)?;
            }
            ("Ljavax/crypto/Cipher;", "doFinal", [r, bytes, range @ ..]) => {
                let data = self.byte_part(bytes, range)?;
                self.tick(data.len() / 64, "cipher budget")?;
                self.spend(
                    (data.len() + 16) * std::mem::size_of::<V>(),
                    "cipher budget",
                )?;
                let key = Aes::new(&self.byte_part(self.field(r, "key", "cipher key")?, &[])?)?;
                let iv = match self.field(r, "iv", "cipher")? {
                    N(_) => [0; 16],
                    iv => self.byte_part(iv, &[])?.try_into().map_err(|_| BAD_IV)?,
                };
                let data = key.run(
                    self.field(r, "mode", "cipher")?.text()?,
                    self.field(r, "padded", "cipher")? == &N(1),
                    self.field(r, "encrypt", "cipher")? == &N(1),
                    iv,
                    data,
                )?;
                let data = data.into_iter().map(|b| N(b as i8 as i64)).collect();
                return self.collection("[B", data);
            }
            _ => return self.common(m, args, depth),
        }
        Ok(N(0))
    }
}
