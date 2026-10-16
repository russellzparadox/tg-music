// NOT captured from the live services: the sandbox that wrote these could not
// reach iTunes, Deezer or MusicBrainz (proxy 403). They follow the documented
// response shapes. Replace with real captures when possible.

const itunesBody = '''
{"resultCount":2,"results":[
{"wrapperType":"track","kind":"song","artistName":"Coldplay","collectionName":"Parachutes","trackName":"Yellow","primaryGenreName":"Alternative","releaseDate":"2000-07-10T07:00:00Z","trackNumber":5,"trackTimeMillis":269000,"artworkUrl100":"https://is1-ssl.mzstatic.com/image/thumb/Music/aa/bb/source/100x100bb.jpg"},
{"wrapperType":"track","kind":"song","artistName":"Someone","trackName":"No Extras"}
]}''';

const deezerBody = '''
{"data":[
{"id":1,"title":"Yellow","title_short":"Yellow","duration":267,"artist":{"id":9,"name":"Coldplay"},"album":{"id":2,"title":"Parachutes","cover_big":"https://e-cdns-images.dzcdn.net/images/cover/x/500x500-000000-80-0-0.jpg","cover_xl":"https://e-cdns-images.dzcdn.net/images/cover/x/1000x1000-000000-80-0-0.jpg"}}
],"total":1}''';

const deezerErrorBody =
    '{"error":{"type":"Exception","message":"Quota limit exceeded","code":4}}';

const musicBrainzBody = '''
{"created":"2026-01-01T00:00:00Z","count":1,"offset":0,"recordings":[
{"id":"rec1","score":100,"title":"Yellow","length":266000,
"artist-credit":[{"name":"Coldplay","joinphrase":"","artist":{"id":"a1","name":"Coldplay"}}],
"releases":[
{"id":"rel-late","title":"Greatest Hits","date":"2015-01-01","media":[{"position":1,"track":[{"number":"3"}]}]},
{"id":"rel-early","title":"Parachutes","date":"2000-07-10","media":[{"position":1,"track":[{"number":"5"}]}]}
]}]}''';
