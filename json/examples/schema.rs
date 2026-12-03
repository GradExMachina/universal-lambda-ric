fn main() {
    println!("{}", serde_json::to_string(fadews_json::RECORDS).unwrap());
}
