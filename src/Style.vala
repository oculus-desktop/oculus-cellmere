/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Cellmere.Style {
    /** Loads the app's CSS (the shared rules come from liboculuscraft). Call once the display exists. */
    public void load () {
        OculusCraft.Style.load ("cellmere", """
            /* The in-cell editor is part of the sheet, which is white in both styles. */
            text.cellmere-editor {
                background-color: white;
                color: black;
                caret-color: black;
                padding: 0 3px;
                box-shadow: 0 0 0 2px @accent_color;
            }

            .cellmere-accent {
                color: @accent_color;
            }

            cellmere-sheet:focus-visible {
                outline: 2px solid @accent_color;
                outline-offset: -2px;
            }

            .cellmere-formula-bar,
            .cellmere-status-bar {
                padding: 3px 6px;
            }

            .cellmere-tabs button {
                min-height: 0;
                padding: 3px 12px;
            }
        """);
    }
}
