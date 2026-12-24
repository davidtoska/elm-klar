package main

import (
	"database/sql"
	"errors"
	"io/fs"
	"net/http"
	"net/url"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// account is the signed-in user of a request. Every demo identity may do everything a
// signed-in user can; the only permission is klar.SignedIn.
type account struct {
	ID       int64
	Username string
}

func (*account) Can(string) bool     { return true }
func (a *account) AuditName() string { return a.Username }

type ctx = klar.Ctx[*account]

// viewer is the id of the signed-in user, 0 for a stranger on an Anyone route.
func viewer(c *ctx) int64 {
	if c.User == nil {
		return 0
	}
	return c.User.ID
}

// newApp opens the database and registers every route of the RealWorld API.
func newApp(path string, files fs.FS) (*klar.App[*account], error) {
	app, err := klar.Open(klar.Config[*account]{
		Name: "conduit", Database: path, Migrations: migrations, Files: files,
		SessionHeader: true,
		LoadUser: func(db klar.DB, id int64) (*account, error) {
			a := &account{ID: id}
			return a, db.QueryRow(`SELECT username FROM users WHERE id=?`, id).Scan(&a.Username)
		},
		// Identities have no password, so POST /api/session never signs anyone in.
		Credentials: func(klar.DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session: func(c *ctx) (any, error) {
			u, err := user(c.DB, c.User.ID, "")
			return map[string]any{"user": u}, err
		},
		ErrorBody: func(_ *http.Request, p *klar.Problem) any {
			errs := map[string][]string{"body": {p.Message}}
			if p.Code == "notFound" && p.Message == "That record does not exist." {
				errs["body"] = []string{"Not found."} // the text this API always gave a missing record
			}
			if len(p.Fields) > 0 {
				errs = map[string][]string{}
				for field, message := range p.Fields {
					errs[field] = []string{message}
				}
			}
			return map[string]any{"errors": errs}
		},
	})
	if err != nil {
		return nil, err
	}
	app.Route("GET /api/demo/users", klar.Public, demoUsers)
	app.Query("POST /api/users/login", klar.Public, login)
	app.Route("POST /api/users", klar.Anyone, register)
	app.Route("GET /api/user", klar.SignedIn, currentUser)
	app.Route("PUT /api/user", klar.SignedIn, updateUser)
	app.Route("GET /api/profiles/{username}", klar.Anyone, getProfile)
	app.Route("POST /api/profiles/{username}/follow", klar.SignedIn, follow)
	app.Route("DELETE /api/profiles/{username}/follow", klar.SignedIn, follow)
	app.Route("GET /api/articles", klar.Anyone, listArticles(false))
	app.Route("GET /api/articles/feed", klar.SignedIn, listArticles(true))
	app.Route("POST /api/articles", klar.SignedIn, saveArticle)
	app.Route("GET /api/articles/{slug}", klar.Anyone, getArticle)
	app.Route("PUT /api/articles/{slug}", klar.SignedIn, saveArticle)
	app.Route("DELETE /api/articles/{slug}", klar.SignedIn, deleteArticle)
	app.Route("POST /api/articles/{slug}/favorite", klar.SignedIn, favorite)
	app.Route("DELETE /api/articles/{slug}/favorite", klar.SignedIn, favorite)
	app.Route("GET /api/articles/{slug}/comments", klar.Anyone, listComments)
	app.Route("POST /api/articles/{slug}/comments", klar.SignedIn, addComment)
	app.Route("DELETE /api/articles/{slug}/comments/{id}", klar.SignedIn, deleteComment)
	app.Route("GET /api/tags", klar.Public, tags)
	return app, nil
}

func invalid(c *ctx, field, message string) error { return c.Invalid(field, message, message) }
func forbid(c *ctx, message string) error {
	return c.Fail(403, "forbidden", message, message)
}

// missing turns "no such row" into the 404 klar sends; any other error stays a 500.
func missing(c *ctx, err error) error {
	if errors.Is(err, sql.ErrNoRows) {
		return c.NotFound()
	}
	return err
}

// userBody is the user of the RealWorld spec. Its token is for clients that send
// "Authorization: Token"; a browser that sent the cookie only gets an empty one.
func userBody(c *ctx, id int64, withToken bool) (any, error) {
	token := ""
	if withToken {
		token = c.SessionToken()
	}
	u, err := user(c.DB, id, token)
	return map[string]any{"user": u}, err
}

func demoUsers(c *ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT username,bio,image FROM users ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	users := []Profile{}
	for rows.Next() {
		var p Profile
		if err = rows.Scan(&p.Username, &p.Bio, &p.Image); err != nil {
			return nil, err
		}
		users = append(users, p)
	}
	return map[string]any{"profiles": users}, rows.Err()
}

func login(c *ctx) (any, error) {
	var in struct {
		User struct {
			Username string `json:"username"`
			Email    string `json:"email"`
			Password string `json:"password"`
		} `json:"user"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var id int64
	err := c.DB.QueryRow(`SELECT id FROM users WHERE (username=? AND ?<>'') OR (email=? AND ?<>'')`, in.User.Username, in.User.Username, in.User.Email, in.User.Email).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, invalid(c, "username", "Choose an existing demo identity.")
	}
	if err != nil {
		return nil, err
	}
	if err = c.SignIn(id); err != nil {
		return nil, err
	}
	return userBody(c, id, true)
}

func validUsername(name string) bool {
	if len(name) < 2 || len(name) > 32 {
		return false
	}
	for _, r := range name {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
			return false
		}
	}
	return true
}

func register(c *ctx) (any, error) {
	var in struct {
		User struct {
			Username string `json:"username"`
			Email    string `json:"email"`
			Password string `json:"password"`
		} `json:"user"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	name := in.User.Username
	if !validUsername(name) {
		return nil, invalid(c, "username", "Use 2–32 letters, digits, dashes or underscores.")
	}
	var exists bool
	if err := c.DB.QueryRow(`SELECT EXISTS(SELECT 1 FROM users WHERE username=?)`, name).Scan(&exists); err != nil {
		return nil, err
	}
	if exists {
		return nil, invalid(c, "username", "This username is already taken.")
	}
	result, err := c.DB.Exec(`INSERT INTO users(username,email) VALUES(?,?)`, name, strings.ToLower(name)+"@example.test")
	if err != nil {
		return nil, err
	}
	id, err := result.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err = c.SignIn(id); err != nil {
		return nil, err
	}
	return userBody(c, id, true)
}

func currentUser(c *ctx) (any, error) {
	return userBody(c, c.User.ID, c.R.Header.Get("Authorization") != "")
}

func updateUser(c *ctx) (any, error) {
	id := c.User.ID
	u, err := user(c.DB, id, "")
	if err != nil {
		return nil, err
	}
	var in struct {
		User struct {
			Username *string `json:"username"`
			Email    *string `json:"email"`
			Bio      *string `json:"bio"`
			Image    *string `json:"image"`
			Password *string `json:"password"`
		} `json:"user"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if in.User.Username != nil {
		u.Username = *in.User.Username
	}
	if in.User.Email != nil {
		u.Email = *in.User.Email
	}
	if in.User.Bio != nil {
		u.Bio = *in.User.Bio
	}
	if in.User.Image != nil {
		u.Image = *in.User.Image
	}
	if !validUsername(u.Username) {
		return nil, invalid(c, "username", "Use 2–32 letters, digits, dashes or underscores.")
	}
	if len(u.Email) > 254 || !strings.HasSuffix(u.Email, "@example.test") {
		return nil, invalid(c, "email", "Use an @example.test address for this demo.")
	}
	if len(u.Bio) > 2000 {
		return nil, invalid(c, "bio", "Keep your bio under 2,000 bytes.")
	}
	if u.Image != "" {
		imageURL, e := url.Parse(u.Image)
		if e != nil || imageURL.Scheme != "https" || imageURL.Host == "" || len(u.Image) > 2000 {
			return nil, invalid(c, "image", "Use an HTTPS image URL, or leave it empty for initials.")
		}
	}
	for _, f := range []struct{ key, value string }{{"username", u.Username}, {"email", u.Email}} {
		var exists bool
		if err = c.DB.QueryRow(`SELECT EXISTS(SELECT 1 FROM users WHERE `+f.key+`=? AND id<>?)`, f.value, id).Scan(&exists); err != nil {
			return nil, err
		}
		if exists {
			return nil, invalid(c, f.key, "Already taken by another demo identity.")
		}
	}
	if _, err = c.DB.Exec(`UPDATE users SET username=?,email=?,bio=?,image=? WHERE id=?`, u.Username, u.Email, u.Bio, u.Image, id); err != nil {
		return nil, err
	}
	if c.R.Header.Get("Authorization") != "" {
		u.Token = c.SessionToken()
	}
	return map[string]any{"user": u}, nil
}

func profileID(c *ctx) (id int64, err error) {
	err = c.DB.QueryRow(`SELECT id FROM users WHERE username=?`, c.R.PathValue("username")).Scan(&id)
	return id, missing(c, err)
}

func getProfile(c *ctx) (any, error) {
	id, err := profileID(c)
	if err != nil {
		return nil, err
	}
	p, err := profile(c.DB, id, viewer(c))
	return map[string]any{"profile": p}, err
}

func follow(c *ctx) (any, error) {
	id, err := profileID(c)
	if err != nil {
		return nil, err
	}
	me := c.User.ID
	if id == me {
		return nil, invalid(c, "username", "You cannot follow yourself.")
	}
	if c.R.Method == "POST" {
		_, err = c.DB.Exec(`INSERT OR IGNORE INTO follows VALUES(?,?)`, me, id)
	} else {
		_, err = c.DB.Exec(`DELETE FROM follows WHERE follower_id=? AND author_id=?`, me, id)
	}
	if err != nil {
		return nil, err
	}
	return getProfile(c)
}

func tags(c *ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT DISTINCT tag FROM tags ORDER BY tag`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	list := []string{}
	for rows.Next() {
		var tag string
		if err = rows.Scan(&tag); err != nil {
			return nil, err
		}
		list = append(list, tag)
	}
	return map[string]any{"tags": list}, rows.Err()
}
