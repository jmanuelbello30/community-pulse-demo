import { Injectable } from '@angular/core';
import { Subject } from 'rxjs';

/** Tells the list that a complaint changed on the server, so it reads its page again. */
@Injectable({ providedIn: 'root' })
export class ManagementSync {
  readonly changed$ = new Subject<string>();
}
