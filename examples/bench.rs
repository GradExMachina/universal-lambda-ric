use fadews_lambda_ric_core::{Client, Error, Event, Field};

fn main() -> Result<(), Error> {
    let mut c = Client::new(&std::env::var("AWS_LAMBDA_RUNTIME_API").unwrap(), "rust")?;
    let mut e = Event::default();
    let n: usize = std::env::args().nth(1).unwrap().parse().unwrap();
    let chunks: usize = std::env::args().nth(2).unwrap().parse().unwrap();
    for _ in 0..n {
        c.poll(&mut e)?;
        let mut r = e.reply();
        r.content_type = e.header(Field::ContentType);
        if chunks == 0 {
            c.respond(r, e.body())?;
        } else {
            let mut s = c.stream(r)?;
            for _ in 0..chunks {
                s.write(e.body())?;
            }
            s.finish(None)?;
        }
    }
    Ok(())
}
