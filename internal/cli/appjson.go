package cli

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"path/filepath"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/menu"
	"github.com/fascari/payments-manager/internal/settings"
	"github.com/fascari/payments-manager/internal/update"
	"github.com/fascari/payments-manager/pkg/boundedio"
	"github.com/fascari/payments-manager/pkg/filelock"
)

const (
	// appVersion is independent of the payout protocol version, which the installer relies on.
	appFlag    = "--app-json"
	appVersion = 1

	maxAppRequest = 4096

	appView          appAction = "view"
	appRefresh       appAction = "refresh"
	appDo            appAction = "do"
	appAlertAdd      appAction = "alert-add"
	appUpdateCheck   appAction = "update-check"
	appUpdateInstall appAction = "update-install"

	appInvalid         appCode = "invalid"
	appVersionMismatch appCode = "version"
	appInvalidTarget   appCode = "invalid-target"
	appNoRate          appCode = "no-rate"
	appUpdateFailure   appCode = "update-failed"
	appStateFailure    appCode = "state-failed"
)

type (
	appAction string
	appCode   string

	appRequest struct {
		Version int       `json:"version"`
		Action  appAction `json:"action"`
		Command string    `json:"command,omitempty"`
		Args    []string  `json:"args,omitempty"`
		Value   string    `json:"value,omitempty"`
	}

	appResponse struct {
		Version         int         `json:"version"`
		Error           appCode     `json:"error,omitempty"`
		Model           *menu.Model `json:"model,omitempty"`
		DisplayVersion  string      `json:"display_version,omitempty"`
		Interval        string      `json:"interval,omitempty"`
		AlertDefault    string      `json:"alert_default,omitempty"`
		Update          *appUpdate  `json:"update,omitempty"`
		Installer       string      `json:"installer,omitempty"`
		InstallerSHA256 string      `json:"installer_sha256,omitempty"`
	}

	appUpdate struct {
		Status updateStatus `json:"status"`
		Tag    string       `json:"tag,omitempty"`
		Dev    bool         `json:"dev,omitempty"`
	}
)

func (r Runner) appJSON(ctx context.Context, input io.Reader) string {
	reply := r.appReply(ctx, input)
	data, err := json.Marshal(reply)
	if err != nil {
		return fmt.Sprintf("{\"version\":%d,\"error\":%q}\n", appVersion, appInvalid)
	}
	return string(data) + "\n"
}

func (r Runner) appReply(ctx context.Context, input io.Reader) appResponse {
	var req appRequest
	data, err := boundedio.ReadAll(input, maxAppRequest)
	if err != nil || json.Unmarshal(data, &req) != nil {
		return appFailure(appInvalid)
	}
	if req.Version != appVersion {
		return appFailure(appVersionMismatch)
	}
	switch req.Action {
	case appView:
		return r.appModel(r.cachedView(), "")
	case appRefresh:
		return r.appModel(r.tick(ctx), "")
	case appDo:
		return r.appCommand(ctx, menu.Action(req.Command), req.Args)
	case appAlertAdd:
		return r.appModel(r.cachedView(), r.addAlertText(ctx, req.Value))
	case appUpdateCheck:
		return r.checkUpdate(ctx)
	case appUpdateInstall:
		return r.installUpdate(ctx)
	default:
		return appFailure(appInvalid)
	}
}

func (r Runner) appCommand(ctx context.Context, action menu.Action, args []string) appResponse {
	err := r.applyCommand(ctx, action, args)
	switch {
	case errors.Is(err, errUnknownCommand), errors.Is(err, errMissingArgs), errors.Is(err, settings.ErrInvalid):
		return appFailure(appInvalid)
	case err != nil:
		return appFailure(appStateFailure)
	default:
		return r.appModel(r.cachedView(), "")
	}
}

func appFailure(code appCode) appResponse {
	return appResponse{
		Version: appVersion,
		Error:   code,
	}
}

func (r Runner) appModel(view menu.View, code appCode) appResponse {
	reply := appResponse{
		Version:        appVersion,
		Error:          code,
		Model:          new(menu.BuildModel(view)),
		DisplayVersion: cmp.Or(r.cfg.DisplayVersion, r.cfg.Version),
		Interval:       r.settings.Interval(),
	}
	if view.Quote != nil {
		reply.AlertDefault = locale.For(view.Language).Number(view.Quote.Price)
	}
	return reply
}

func (r Runner) cachedView() menu.View {
	cached, lastOK := r.refresher().Cached()
	return menu.View{
		Quote:     cached,
		LastOK:    lastOK,
		Now:       r.now(),
		Location:  r.cfg.Location,
		Language:  r.language(),
		Alerts:    r.alerts.List(),
		Providers: r.providers().Views(),
		Interval:  r.settings.Interval(),
	}
}

func (r Runner) addAlertText(ctx context.Context, text string) appCode {
	cached, _ := r.refresher().Cached()
	if cached == nil {
		return appNoRate
	}
	target, err := alert.ParseTarget(text)
	if err != nil {
		return appInvalidTarget
	}
	if r.alerts.Add(ctx, target, cached.Price) != nil {
		return appStateFailure
	}
	return ""
}

func (r Runner) checkUpdate(ctx context.Context) appResponse {
	release, err := update.Latest(ctx, r.dep.Updates)
	if err != nil {
		return r.updateReply(updateFailed, "")
	}
	return r.updateReply(r.classify(release, updateArch(ctx)), release.Tag)
}

// installUpdate stores the installer instead of running it, because the app
// must quit first so the installer can replace the running bundle.
func (r Runner) installUpdate(ctx context.Context) appResponse {
	lock, err := filelock.LockContext(ctx, filepath.Join(r.cfg.ConfigDir, ".update.lock"))
	if err != nil {
		return appFailure(appUpdateFailure)
	}
	defer func() {
		_ = lock.Close()
	}()
	release, err := update.Latest(ctx, r.dep.Updates)
	if err != nil {
		return appFailure(appUpdateFailure)
	}
	if status := r.classify(release, updateArch(ctx)); status != updateAvailable {
		return r.updateReply(status, release.Tag)
	}
	prepared, err := release.PrepareInstaller(ctx, r.dep.Updates, filepath.Join(r.cfg.ConfigDir, ".update"))
	if err != nil {
		return appFailure(appUpdateFailure)
	}
	reply := r.updateReply(updateAvailable, release.Tag)
	reply.Installer = prepared.Path
	reply.InstallerSHA256 = prepared.SHA256
	return reply
}

func (r Runner) updateReply(status updateStatus, tag string) appResponse {
	return appResponse{
		Version: appVersion,
		Update: &appUpdate{
			Status: status,
			Tag:    tag,
			Dev:    r.cfg.Version == devVersion,
		},
	}
}
