//! Maps and sets that can put back what an edit changed.
//!
//! This file is part of the pdf_manipulator host layer (NOT upstream).
//!
//! An edit of a live editor runs all or nothing. Copying the edit state before
//! each one would make edit N cost the N-1 before it, so these keep, while a
//! journal is open, the value a key had before its first change, and put those
//! back. The cost of an undoable edit is what it touches.
//!
//! Reading goes through `Deref` to the `HashMap` or `HashSet`. There is no
//! `DerefMut`: every way to change one is a method here that records first, so
//! a new way to change one does not compile until it is added.

use std::borrow::Borrow;
use std::collections::hash_map::Entry;
use std::collections::{HashMap, HashSet};
use std::hash::Hash;
use std::ops::Deref;

/// One step of an undoable operation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Step {
    Begin,
    Commit,
    Rollback,
}

/// What can undo its changes since `Begin`.
pub(crate) trait Journal {
    fn step(&mut self, step: Step);
}

impl<K: Eq + Hash + Clone, V: Clone> Journal for JournalMap<K, V> {
    fn step(&mut self, step: Step) {
        match step {
            Step::Begin => self.begin(),
            Step::Commit => self.commit(),
            Step::Rollback => self.rollback(),
        }
    }
}

impl<T: Eq + Hash + Clone> Journal for JournalSet<T> {
    fn step(&mut self, step: Step) {
        match step {
            Step::Begin => self.begin(),
            Step::Commit => self.commit(),
            Step::Rollback => self.rollback(),
        }
    }
}

/// A `HashMap` that can undo the changes made since [`Self::begin`].
#[derive(Debug, Clone)]
pub(crate) struct JournalMap<K, V> {
    map: HashMap<K, V>,
    /// What each key changed since `begin` held then: `None` for no entry.
    /// `None` itself when no journal is open.
    before: Option<HashMap<K, Option<V>>>,
}

impl<K: Eq + Hash + Clone, V: Clone> JournalMap<K, V> {
    pub(crate) fn new() -> Self {
        Self { map: HashMap::new(), before: None }
    }

    /// Starts recording. Allocates nothing until something changes.
    pub(crate) fn begin(&mut self) {
        debug_assert!(self.before.is_none(), "a journal is already open");
        self.before = Some(HashMap::new());
    }

    /// Keeps the changes made since `begin`.
    pub(crate) fn commit(&mut self) {
        debug_assert!(self.before.is_some(), "the journal is gone: the map was replaced as a whole while it was open");
        self.before = None;
    }

    /// Puts back every entry changed since `begin`.
    pub(crate) fn rollback(&mut self) {
        debug_assert!(self.before.is_some(), "the journal is gone: the map was replaced as a whole while it was open");
        for (key, old) in self.before.take().into_iter().flatten() {
            match old {
                Some(value) => self.map.insert(key, value),
                None => self.map.remove(&key),
            };
        }
    }

    fn record(&mut self, key: &K) {
        if let Some(before) = &mut self.before {
            if !before.contains_key(key) {
                before.insert(key.clone(), self.map.get(key).cloned());
            }
        }
    }

    fn record_all(&mut self) {
        if self.before.is_some() {
            let keys: Vec<K> = self.map.keys().cloned().collect();
            for key in &keys {
                self.record(key);
            }
        }
    }

    pub(crate) fn insert(&mut self, key: K, value: V) -> Option<V> {
        self.record(&key);
        self.map.insert(key, value)
    }

    pub(crate) fn remove<Q>(&mut self, key: &Q) -> Option<V>
    where
        K: Borrow<Q>,
        Q: Hash + Eq + ?Sized,
    {
        if let Some((key, _)) = self.map.get_key_value(key) {
            let key = key.clone();
            self.record(&key);
            return self.map.remove(key.borrow());
        }
        None
    }

    pub(crate) fn get_mut<Q>(&mut self, key: &Q) -> Option<&mut V>
    where
        K: Borrow<Q>,
        Q: Hash + Eq + ?Sized,
    {
        if let Some((found, _)) = self.map.get_key_value(key) {
            let found = found.clone();
            self.record(&found);
        }
        self.map.get_mut(key)
    }

    pub(crate) fn entry(&mut self, key: K) -> Entry<'_, K, V> {
        self.record(&key);
        self.map.entry(key)
    }

    pub(crate) fn clear(&mut self) {
        self.record_all();
        self.map.clear();
    }

    pub(crate) fn values_mut(&mut self) -> std::collections::hash_map::ValuesMut<'_, K, V> {
        self.record_all();
        self.map.values_mut()
    }

    pub(crate) fn iter_mut(&mut self) -> std::collections::hash_map::IterMut<'_, K, V> {
        self.record_all();
        self.map.iter_mut()
    }

    pub(crate) fn retain(&mut self, keep: impl FnMut(&K, &mut V) -> bool) {
        self.record_all();
        self.map.retain(keep);
    }
}

impl<K: Eq + Hash + Clone, V: Clone> Deref for JournalMap<K, V> {
    type Target = HashMap<K, V>;
    fn deref(&self) -> &HashMap<K, V> {
        &self.map
    }
}

impl<'a, K: Eq + Hash + Clone, V: Clone> IntoIterator for &'a JournalMap<K, V> {
    type Item = (&'a K, &'a V);
    type IntoIter = std::collections::hash_map::Iter<'a, K, V>;
    fn into_iter(self) -> Self::IntoIter {
        self.map.iter()
    }
}

impl<K: Eq + Hash + Clone, V: Clone> Extend<(K, V)> for JournalMap<K, V> {
    fn extend<I: IntoIterator<Item = (K, V)>>(&mut self, entries: I) {
        for (key, value) in entries {
            self.insert(key, value);
        }
    }
}

/// A `HashSet` that can undo the changes made since [`Self::begin`].
#[derive(Debug, Clone)]
pub(crate) struct JournalSet<T> {
    set: HashSet<T>,
    /// Whether each value changed since `begin` was in the set then.
    before: Option<HashMap<T, bool>>,
}

impl<T: Eq + Hash + Clone> JournalSet<T> {
    pub(crate) fn new() -> Self {
        Self { set: HashSet::new(), before: None }
    }

    pub(crate) fn begin(&mut self) {
        debug_assert!(self.before.is_none(), "a journal is already open");
        self.before = Some(HashMap::new());
    }

    pub(crate) fn commit(&mut self) {
        debug_assert!(self.before.is_some(), "the journal is gone: the map was replaced as a whole while it was open");
        self.before = None;
    }

    pub(crate) fn rollback(&mut self) {
        debug_assert!(self.before.is_some(), "the journal is gone: the map was replaced as a whole while it was open");
        for (value, was_in) in self.before.take().into_iter().flatten() {
            if was_in {
                self.set.insert(value);
            } else {
                self.set.remove(&value);
            }
        }
    }

    fn record(&mut self, value: &T) {
        if let Some(before) = &mut self.before {
            if !before.contains_key(value) {
                before.insert(value.clone(), self.set.contains(value));
            }
        }
    }

    pub(crate) fn insert(&mut self, value: T) -> bool {
        self.record(&value);
        self.set.insert(value)
    }

    pub(crate) fn remove<Q>(&mut self, value: &Q) -> bool
    where
        T: Borrow<Q>,
        Q: Hash + Eq + ?Sized,
    {
        if let Some(found) = self.set.get(value).cloned() {
            self.record(&found);
        }
        self.set.remove(value)
    }

    pub(crate) fn clear(&mut self) {
        if self.before.is_some() {
            let all: Vec<T> = self.set.iter().cloned().collect();
            for value in &all {
                self.record(value);
            }
        }
        self.set.clear();
    }
}

impl<T: Eq + Hash + Clone> Deref for JournalSet<T> {
    type Target = HashSet<T>;
    fn deref(&self) -> &HashSet<T> {
        &self.set
    }
}

impl<'a, T: Eq + Hash + Clone> IntoIterator for &'a JournalSet<T> {
    type Item = &'a T;
    type IntoIter = std::collections::hash_set::Iter<'a, T>;
    fn into_iter(self) -> Self::IntoIter {
        self.set.iter()
    }
}

impl<T: Eq + Hash + Clone> Extend<T> for JournalSet<T> {
    fn extend<I: IntoIterator<Item = T>>(&mut self, values: I) {
        for value in values {
            self.insert(value);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A small deterministic generator, so a failure names its seed.
    struct Random(u64);

    impl Random {
        fn below(&mut self, bound: u64) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0 % bound
        }
    }

    /// One random change, made to the journal map and to a plain one.
    fn change(random: &mut Random, journal: &mut JournalMap<u64, Vec<u64>>, plain: &mut HashMap<u64, Vec<u64>>) {
        let key = random.below(8);
        let value = random.below(100);
        match random.below(11) {
            0 => assert_eq!(journal.insert(key, vec![value]), plain.insert(key, vec![value])),
            1 => assert_eq!(journal.remove(&key), plain.remove(&key)),
            2 => {
                if let Some(list) = journal.get_mut(&key) {
                    list.push(value);
                }
                if let Some(list) = plain.get_mut(&key) {
                    list.push(value);
                }
            },
            3 => {
                journal.entry(key).or_default().push(value);
                plain.entry(key).or_default().push(value);
            },
            4 => {
                journal.values_mut().for_each(|list| list.push(value));
                plain.values_mut().for_each(|list| list.push(value));
            },
            5 => {
                journal.iter_mut().filter(|(k, _)| **k == key).for_each(|(_, list)| list.clear());
                plain.iter_mut().filter(|(k, _)| **k == key).for_each(|(_, list)| list.clear());
            },
            6 => {
                journal.retain(|k, _| *k != key);
                plain.retain(|k, _| *k != key);
            },
            7 => {
                journal.extend([(key, vec![value]), (key + 1, Vec::new())]);
                plain.extend([(key, vec![value]), (key + 1, Vec::new())]);
            },
            8 if random.below(5) == 0 => {
                journal.clear();
                plain.clear();
            },
            _ => {
                journal.insert(key, Vec::new());
                plain.insert(key, Vec::new());
            },
        }
    }

    #[test]
    fn a_rollback_puts_a_map_back_and_without_one_it_is_a_hash_map() {
        for seed in 1..2000u64 {
            let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15));
            let mut journal = JournalMap::new();
            let mut plain = HashMap::new();
            for _ in 0..random.below(12) {
                change(&mut random, &mut journal, &mut plain);
            }
            assert_eq!(*journal, plain, "seed {seed}: without a journal");

            journal.begin();
            let at_begin = plain.clone();
            for _ in 0..random.below(20) {
                change(&mut random, &mut journal, &mut plain);
                assert_eq!(*journal, plain, "seed {seed}: under a journal");
            }
            if random.below(2) == 0 {
                journal.commit();
                assert_eq!(*journal, plain, "seed {seed}: committed");
            } else {
                journal.rollback();
                assert_eq!(*journal, at_begin, "seed {seed}: rolled back");
            }
            // A later edit starts clean.
            let at_begin = journal.clone();
            let mut plain = (*journal).clone();
            journal.begin();
            change(&mut random, &mut journal, &mut plain);
            journal.rollback();
            assert_eq!(*journal, *at_begin, "seed {seed}: a second edit");
        }
    }

    #[test]
    fn a_rollback_puts_a_set_back_and_without_one_it_is_a_hash_set() {
        for seed in 1..2000u64 {
            let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15));
            let mut journal = JournalSet::new();
            let mut plain = HashSet::new();
            for round in 0..2 {
                if round == 1 {
                    journal.begin();
                }
                let at_begin = plain.clone();
                for _ in 0..random.below(15) {
                    let value = random.below(8);
                    match random.below(5) {
                        0 | 1 => assert_eq!(journal.insert(value), plain.insert(value)),
                        2 => assert_eq!(journal.remove(&value), plain.remove(&value)),
                        3 if random.below(4) == 0 => {
                            journal.clear();
                            plain.clear();
                        },
                        _ => {
                            journal.extend([value, value + 1]);
                            plain.extend([value, value + 1]);
                        },
                    }
                    assert_eq!(*journal, plain, "seed {seed}");
                }
                if round == 1 {
                    journal.rollback();
                    assert_eq!(*journal, at_begin, "seed {seed}: rolled back");
                }
            }
        }
    }
}
