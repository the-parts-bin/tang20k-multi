/* What went wrong with a core, for both menus (menu_ui.c, cores/launcher). */
#pragma once
#include <stddef.h>
#include "core_image.h"
#include "exfat.h"

static inline const char *error_text(int e)
{
    switch (e) {
        case -12:
        case -14:
            return "No SD card found.";
        case -11:
        case -13:
        case -15:
        case -16:
            return "The SD card could not be read.";
        case XF_ERR_NO_FS:
            return "The SD card has no exFAT partition.";
        case XF_ERR_NOT_FOUND:
            return "The file is not there any more.";
        case XF_ERR_DAMAGED:
            return "The filesystem is damaged, or the image is empty.";
        case XF_ERR_TOO_BIG:
            return "The file is too big.";
        case XF_ERR_FRAGMENTED:
            return "The image is in several pieces on the card: delete it and copy it again.";
        case CORE_ERR_SAVE:
            return "This game's file in saves/ is too short, or in several pieces on the card.";
        case XF_ERR_DIRTY:
            return "The card was not ejected properly: check it on a computer, for saves.";
        case XF_ERR_FULL:
            return "There is no room on the card for the file with this game's saves.";
        case CORE_ERR_FORMAT:
        case CORE_ERR_CRC:
        case CORE_ERR_DATA:
            return "The core's file is damaged, or not a core.";
        case CORE_ERR_CLOCK:
            return "The clock generator can't be set to what this core needs.";
        case CORE_ERR_NO_LAUNCH:
            return "This core takes no image.";
        default:
            return NULL;
    }
}
