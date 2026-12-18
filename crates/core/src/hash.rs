//! Use foldhash for tile and style keys, including numeric IDs.
//! A fixed seed keeps iteration reproducible within a given build.

pub type KeyState = foldhash::fast::FixedState;

pub type HashMap<K, V> = std::collections::HashMap<K, V, KeyState>;
pub type HashSet<K> = std::collections::HashSet<K, KeyState>;
pub type IndexMap<K, V> = indexmap::IndexMap<K, V, KeyState>;
