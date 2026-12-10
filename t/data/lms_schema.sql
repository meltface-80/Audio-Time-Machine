-- Lyrion's own tables the indexer reads, as Lyrion's schema (SQL/SQLite/schema_*_up.sql of LMS-Community/slimserver,
-- at 46663a9) leaves them; dumped with sqlite3 .schema, indexes left out. Used only to build the tests' library.db.
CREATE TABLE tracks (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	url text NOT NULL COLLATE NOCASE,	-- bug 17457: url needs to be case insensitive, or some import actions on Windows might fail
	title blob,
	titlesort text,
	titlesearch text,
	customsearch text,
	album int(10),
	tracknum int(10),
	content_type varchar(255),
	timestamp int(10),
	filesize int(10),
	audio_size int(10),
	audio_offset int(10),
	year smallint(5),
	secs float,
	cover blob,
	vbr_scale varchar(255),
	bitrate float,
	samplerate int(10),
	samplesize int(10),
	channels tinyint(1),
	block_alignment int(10),
	endian bool,
	bpm smallint(5),
	tagversion varchar(255),
	drm bool,
	disc tinyint(1),
	audio bool,
	remote bool,
	lossless bool,
	lyrics text COLLATE NOCASE, -- needs to be text so that searches are case insensitive.
	musicbrainz_id varchar(40),	-- musicbrainz uuid (36 bytes of text)
	musicmagic_mixable bool,
	replay_gain float,
	replay_peak float,
	extid varchar(64), 
	primary_artist int(10), 
	urlmd5 char(32) NOT NULL default '0', 
	coverid char(8) default NULL, 
	cover_cached char(1) default NULL, 
	virtual char(1) default NULL,
	added_time int(10) default NULL,
	updated_time int(10) default NULL, dlna_profile varchar(32), hash char(8), work integer, subtitle blob, grouping blob, performance blob, discsubtitle blob,
	FOREIGN KEY (`album`) REFERENCES `albums` (`id`) ON DELETE CASCADE
);
CREATE TABLE albums (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title blob,
  titlesort text,
  titlesearch text,
  customsearch text,
  compilation bool,
  year  smallint(5),
  artwork char(8), -- pointer to a track coverid that contains artwork
  disc  tinyint(1),
  discc  tinyint(1),
  replay_gain float,
  replay_peak float,
  musicbrainz_id varchar(40),	-- musicbrainz uuid (36 bytes of text)
  musicmagic_mixable bool,
  contributor int(10)
, extid varchar(64), release_type varchar(64), subtitle blob, label blob);
CREATE TABLE contributors (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name blob,
  namesort text,
  namesearch text,
  customsearch text,
  musicbrainz_id varchar(40),	-- musicbrainz uuid (36 bytes of text)
  musicmagic_mixable bool
, extid varchar(512), portrait blob default NULL, portraitid char(8) default NULL);
CREATE TABLE contributor_track (
  role  int(10),
  contributor  int(10),
  track  int(10),
  PRIMARY KEY (role,contributor,track),
  FOREIGN KEY (`track`) REFERENCES `tracks` (`id`) ON DELETE CASCADE,
  FOREIGN KEY (`contributor`) REFERENCES `contributors` (`id`) ON DELETE CASCADE 
);
CREATE TABLE genres (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name blob,
  namesort text,
  namesearch text,
  customsearch text,
  musicmagic_mixable bool
);
CREATE TABLE genre_track (
  genre  int(10),
  track  int(10),
  PRIMARY KEY (genre,track),
  FOREIGN KEY (`track`) REFERENCES `tracks` (`id`) ON DELETE CASCADE,
  FOREIGN KEY (`genre`) REFERENCES `genres` (`id`) ON DELETE CASCADE
);
