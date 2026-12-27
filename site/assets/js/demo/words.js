/** The words inside the live devices, taken from the app's own translations. */
const languages = {
  en: {
    personal: 'Personal', work: 'Work', privateBrowsing: 'Private', nothingKept: 'Nothing here is kept',
    search: 'Search', searchField: 'Search or enter address', newTab: 'New tab', closeTab: 'Close tab', closeAll: 'Close all tabs',
    reload: 'Reload', share: 'Share', copy: 'Copy address', more: 'More', copied: 'Copied', shared: 'Ready to share', inApp: 'Waiting in the app',
    closeAllQuestion: 'Close all tabs?', pinsStay: 'Your pinned sites stay.', cancel: 'Cancel',
    moreItems: { pin: 'Pin', split: 'Split view', find: 'Find', size: 'Text size', downloads: 'Downloads', history: 'History', bookmarks: 'Bookmarks', print: 'Print', site: 'Site', spaces: 'Spaces', settings: 'Settings' },
  },
  es: {
    personal: 'Personal', work: 'Trabajo', privateBrowsing: 'Privada', nothingKept: 'Aquí no se guarda nada',
    search: 'Buscar', searchField: 'Buscar o ir a un sitio', newTab: 'Nueva pestaña', closeTab: 'Cerrar pestaña', closeAll: 'Cerrar todas las pestañas',
    reload: 'Recargar', share: 'Compartir', copy: 'Copiar dirección', more: 'Más', copied: 'Se copió', shared: 'Listo para compartir', inApp: 'Te espera en la app',
    closeAllQuestion: '¿Cerrar todas las pestañas?', pinsStay: 'Tus sitios fijados se quedan.', cancel: 'Cancelar',
    moreItems: { pin: 'Fijar', split: 'Vista dividida', find: 'Buscar', size: 'Tamaño del texto', downloads: 'Descargas', history: 'Historial', bookmarks: 'Marcadores', print: 'Imprimir', site: 'Sitio', spaces: 'Espacios', settings: 'Configuración' },
  },
};

export const words = language => languages[language] ?? languages.en;
